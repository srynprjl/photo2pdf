import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:path_provider/path_provider.dart';

import '../core/video_clip.dart';
import '../core/video_timing.dart';

/// Handled in MainActivity, where the phone's media reader turns a time into a
/// JPEG. The work runs off the main thread there.
const MethodChannel _channel = MethodChannel('photo2pdf/video');

/// Turns a time in a video into a JPEG frame.
///
/// Android asks the system media reader. Every other computer runs ffmpeg,
/// which has to be installed: reading video needs a decoder, and the app does
/// not bundle one.
class VideoFrameService {
  VideoFrameService._();

  /// Length of the video in seconds, or `null` when it cannot be read.
  static Future<double?> duration(VideoClip clip) async {
    final String? path = await _pathFor(clip);
    if (path == null) {
      return null;
    }
    if (Platform.isAndroid) {
      try {
        return await _channel.invokeMethod<double>('duration', <String, Object>{
          'path': path,
        });
      } on MissingPluginException {
        return null;
      } on PlatformException catch (error) {
        throw VideoReadException(error.message ?? 'Cannot read the video');
      }
    }

    try {
      final ProcessResult result = await Process.run(
        'ffmpeg',
        <String>['-hide_banner', '-i', path],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      final Object? report = result.stderr;
      return parseFfmpegDuration(report is String ? report : '');
    } on ProcessException {
      throw const VideoToolMissing();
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
    final String? path = await _pathFor(clip);
    if (path == null) {
      return List<Uint8List?>.filled(times.length, null);
    }

    onProgress?.call(0, times.length);
    for (int i = 0; i < times.length; i++) {
      if (isCancelled?.call() ?? false) {
        break;
      }
      final Uint8List? frame = Platform.isAndroid
          ? await _androidFrame(path, times[i], width)
          : await _ffmpegFrame(path, times[i], width);
      frames.add(frame);
      onProgress?.call(i + 1, times.length);
    }
    return frames;
  }

  static Future<Uint8List?> _androidFrame(
    String path,
    double seconds,
    int width,
  ) async {
    try {
      return await _channel.invokeMethod<Uint8List>('frame', <String, Object>{
        'path': path,
        'timeMs': (seconds * 1000).round(),
        'maxWidth': width,
      });
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      throw VideoReadException(error.message ?? 'Cannot read a frame');
    }
  }

  static Future<Uint8List?> _ffmpegFrame(
    String path,
    double seconds,
    int width,
  ) async {
    final List<String> args = <String>[
      '-hide_banner',
      '-loglevel',
      'error',
      '-ss',
      seconds.toStringAsFixed(3),
      '-i',
      path,
      '-frames:v',
      '1',
      // Never stretch a small video; only shrink one wider than asked.
      '-vf',
      "scale=w='min(iw,$width)':h=-2",
      '-q:v',
      '3',
      '-f',
      'image2pipe',
      '-c:v',
      'mjpeg',
      'pipe:1',
    ];
    try {
      final ProcessResult result = await Process.run(
        'ffmpeg',
        args,
        stdoutEncoding: null,
        stderrEncoding: utf8,
      );
      if (result.exitCode != 0) {
        return null;
      }
      final Object? out = result.stdout;
      if (out is List<int> && out.isNotEmpty) {
        return Uint8List.fromList(out);
      }
      return null;
    } on ProcessException {
      throw const VideoToolMissing();
    }
  }

  /// A local path ffmpeg or the phone can open. A browser-style byte clip is
  /// written to a temporary file first.
  static Future<String?> _pathFor(VideoClip clip) async {
    final String? direct = clip.path;
    if (direct != null && direct.isNotEmpty && File(direct).existsSync()) {
      return direct;
    }
    final Uint8List? bytes = clip.bytes;
    if (bytes == null || bytes.isEmpty) {
      return null;
    }
    final Directory dir = await getTemporaryDirectory();
    final String safe = clip.label.replaceAll(RegExp(r'[\\/]'), '_');
    final File file = File('${dir.path}${Platform.pathSeparator}$safe');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}
