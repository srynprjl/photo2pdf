import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../core/video_clip.dart';

/// Reads frames in the browser.
///
/// A hidden video element plays the file from a blob URL. Each page seeks to
/// its time, draws the picture onto a canvas and takes the canvas as a JPEG.
/// The browser must support the file's format (MP4 and WebM work in most).
class VideoFrameService {
  VideoFrameService._();

  /// Length of the video in seconds, or `null` when the browser cannot play
  /// it.
  static Future<double?> duration(VideoClip clip) async {
    final _OpenVideo? open = await _open(clip);
    if (open == null) {
      return null;
    }
    try {
      final double length = open.video.duration;
      return length.isFinite && length > 0 ? length : null;
    } finally {
      _close(open);
    }
  }

  /// One JPEG per time in [times], in the same order. A frame that cannot be
  /// read is `null`. Stops early when [isCancelled] turns true, so the list can
  /// be shorter than [times].
  static Future<List<Uint8List?>> extract(
    VideoClip clip,
    List<double> times, {
    required int width,
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final List<Uint8List?> frames = <Uint8List?>[];
    if (times.isEmpty) {
      return frames;
    }
    final _OpenVideo? open = await _open(clip);
    if (open == null) {
      return List<Uint8List?>.filled(times.length, null);
    }

    onProgress?.call(0, times.length);
    try {
      for (int i = 0; i < times.length; i++) {
        if (isCancelled?.call() ?? false) {
          break;
        }
        frames.add(await _frameAt(open.video, times[i], width));
        onProgress?.call(i + 1, times.length);
        // Hand the thread back so the loading bar repaints between frames.
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
    } finally {
      _close(open);
    }
    return frames;
  }

  static Future<_OpenVideo?> _open(VideoClip clip) async {
    final Uint8List? bytes = clip.bytes;
    if (bytes == null || bytes.isEmpty) {
      return null;
    }
    final String type = clip.mimeType ?? _mimeFor(clip.name);
    final web.Blob blob = web.Blob(
      <JSAny>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: type),
    );
    final String url = web.URL.createObjectURL(blob);
    final web.HTMLVideoElement video = web.HTMLVideoElement();
    video.muted = true;
    video.preload = 'auto';
    video.src = url;
    web.document.body?.appendChild(video);
    try {
      await _whenReady(video);
    } catch (_) {
      _release(video, url);
      return null;
    }
    return _OpenVideo(video, url);
  }

  static void _close(_OpenVideo open) => _release(open.video, open.url);

  static void _release(web.HTMLVideoElement video, String url) {
    video.src = '';
    video.remove();
    web.URL.revokeObjectURL(url);
  }

  /// Resolves once the first picture is decoded, or throws when the browser
  /// rejects the file or takes too long.
  static Future<void> _whenReady(web.HTMLVideoElement video) {
    if (video.readyState >= 2) {
      return Future<void>.value();
    }
    final Completer<void> done = Completer<void>();
    late final JSFunction ready;
    late final JSFunction failed;
    void clean() {
      video.removeEventListener('loadeddata', ready);
      video.removeEventListener('error', failed);
    }

    ready = ((web.Event _) {
      clean();
      if (!done.isCompleted) done.complete();
    }).toJS;
    failed = ((web.Event _) {
      clean();
      if (!done.isCompleted) {
        done.completeError(
          const VideoReadException('The browser cannot play this video.'),
        );
      }
    }).toJS;
    video.addEventListener('loadeddata', ready);
    video.addEventListener('error', failed);
    return done.future.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        clean();
        throw const VideoReadException('The video took too long to load.');
      },
    );
  }

  static Future<Uint8List?> _frameAt(
    web.HTMLVideoElement video,
    double seconds,
    int maxWidth,
  ) async {
    try {
      await _seek(video, seconds);
    } on VideoReadException {
      return null;
    }
    final int videoWidth = video.videoWidth;
    final int videoHeight = video.videoHeight;
    if (videoWidth <= 0 || videoHeight <= 0) {
      return null;
    }
    final int width = videoWidth > maxWidth ? maxWidth : videoWidth;
    final int height = ((videoHeight * width) / videoWidth).round();
    final web.HTMLCanvasElement canvas = web.HTMLCanvasElement();
    canvas.width = width;
    canvas.height = height < 1 ? 1 : height;
    final web.CanvasRenderingContext2D? context =
        canvas.getContext('2d') as web.CanvasRenderingContext2D?;
    if (context == null) {
      return null;
    }
    context.drawImage(video, 0, 0, canvas.width, canvas.height);
    final String data = canvas.toDataURL('image/jpeg', 0.9.toJS);
    final int comma = data.indexOf(',');
    if (comma < 0) {
      return null;
    }
    return base64Decode(data.substring(comma + 1));
  }

  static Future<void> _seek(web.HTMLVideoElement video, double seconds) {
    if ((video.currentTime - seconds).abs() < 0.01 && video.readyState >= 2) {
      return Future<void>.value();
    }
    final Completer<void> done = Completer<void>();
    late final JSFunction onSeeked;
    void clean() {
      video.removeEventListener('seeked', onSeeked);
    }

    onSeeked = ((web.Event _) {
      clean();
      if (!done.isCompleted) done.complete();
    }).toJS;
    video.addEventListener('seeked', onSeeked);
    video.currentTime = seconds;
    return done.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        clean();
        throw const VideoReadException(
          'The browser could not seek in this video.',
        );
      },
    );
  }

  static String _mimeFor(String name) {
    final String lower = name.toLowerCase();
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.avi')) return 'video/x-msvideo';
    if (lower.endsWith('.ogv')) return 'video/ogg';
    return 'video/mp4';
  }
}

/// A video element that is loaded and ready to seek, with its blob URL.
class _OpenVideo {
  const _OpenVideo(this.video, this.url);

  final web.HTMLVideoElement video;
  final String url;
}
