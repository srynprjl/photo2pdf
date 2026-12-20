import 'dart:typed_data';

/// One video chosen to become PDF pages.
class VideoClip {
  const VideoClip({required this.name, this.path, this.bytes, this.mimeType});

  final String name;

  /// Local file path on desktop and Android, when the picker gave one.
  final String? path;

  /// The file's bytes: what the browser needs, and a fallback on Android
  /// when the picker gave no path.
  final Uint8List? bytes;

  /// The type the system reported, when it gave one (a dropped file).
  final String? mimeType;

  String get label => name.isEmpty ? 'video' : name;
}

/// Thrown when a computer has no ffmpeg to read a video with.
class VideoToolMissing implements Exception {
  const VideoToolMissing();

  @override
  String toString() => 'ffmpeg is not installed';
}

/// Thrown when a video is there but cannot be read.
class VideoReadException implements Exception {
  const VideoReadException(this.message);

  final String message;

  @override
  String toString() => message;
}
