import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../core/video_clip.dart';
import '../core/video_timing.dart';

/// Opens the file browser for videos. Returns an empty list when the person
/// cancels.
class VideoPickerService {
  VideoPickerService._();

  static Future<List<VideoClip>> pick() async {
    final List<PlatformFile> files = await FilePicker.pickFiles(
      dialogTitle: 'Choose videos',
      type: FileType.custom,
      allowedExtensions: videoExtensions,
    );
    final List<VideoClip> clips = <VideoClip>[];
    for (final PlatformFile file in files) {
      final String? path = file.path;
      if (!kIsWeb && path != null && path.isNotEmpty) {
        clips.add(VideoClip(name: file.name, path: path));
      } else {
        // A browser and some Android pickers hand over bytes, not a path.
        clips.add(VideoClip(name: file.name, bytes: await file.readAsBytes()));
      }
    }
    return clips;
  }
}
