import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../core/background_job.dart';
import '../core/photo_preparation.dart';
import '../core/platform_decoder.dart';
import '../models/selected_image.dart';

/// Where the picker looks for photos.
enum PhotoSource { gallery, files, camera }

extension PhotoSourceLabels on PhotoSource {
  String get label => switch (this) {
    PhotoSource.gallery => 'Gallery',
    PhotoSource.files => 'Files',
    PhotoSource.camera => 'Camera',
  };
}

/// Called as photos are prepared for the list: `done` of `total` finished.
typedef ImageLoadProgress = void Function(int done, int total);

/// Result of one picker session.
class PickedImages {
  const PickedImages({required this.images, required this.rejected});

  final List<SelectedImage> images;

  /// File names that could not be read as a photo.
  final List<String> rejected;
}

class ImagePickerService {
  ImagePickerService._();

  static final ImagePickerService instance = ImagePickerService._();

  int _nextId = 0;

  /// Opens the gallery or the file browser. Returns `null` when the user
  /// cancels.
  ///
  /// The gallery is the default because it is the shortest way to a photo on a
  /// phone; the file browser stays one setting away for downloads and for the
  /// formats a gallery may hide.
  Future<PickedImages?> pick({
    PhotoSource source = PhotoSource.gallery,
    ImageLoadProgress? onProgress,
  }) async {
    final List<PlatformFile> files = await FilePicker.pickFiles(
      dialogTitle: 'Choose photos',
      type: source == PhotoSource.gallery ? FileType.image : FileType.custom,
      allowedExtensions: source == PhotoSource.gallery
          ? null
          : const <String>[
              'jpg',
              'jpeg',
              'png',
              'webp',
              'heic',
              'heif',
              'avif',
              'bmp',
              'gif',
              'tif',
              'tiff',
            ],
    );

    if (files.isEmpty) {
      return null;
    }

    onProgress?.call(0, files.length);
    final List<SelectedImage> images = <SelectedImage>[];
    final List<String> rejected = <String>[];

    for (int i = 0; i < files.length; i++) {
      final PlatformFile file = files[i];
      final SelectedImage? image = await _toSelected(
        await _readBytes(file),
        file.name,
      );
      if (image == null) {
        rejected.add(file.name);
      } else {
        images.add(image);
      }
      onProgress?.call(i + 1, files.length);
      await _letThePagePaint();
    }

    return PickedImages(images: images, rejected: rejected);
  }

  /// Photos dropped onto the window.
  ///
  /// On desktop they arrive as a path; in a browser they arrive as bytes.
  /// Both are read here, and both go through the same checks as picked files,
  /// so an unsupported file is reported rather than half-added.
  Future<PickedImages> addDropped(
    List<DropItem> items, {
    ImageLoadProgress? onProgress,
  }) async {
    final List<SelectedImage> images = <SelectedImage>[];
    final List<String> rejected = <String>[];

    onProgress?.call(0, items.length);
    for (int i = 0; i < items.length; i++) {
      final DropItem item = items[i];
      final SelectedImage? image = await _toSelected(
        await _readDropped(item),
        item.name,
      );
      if (image == null) {
        rejected.add(item.name);
      } else {
        images.add(image);
      }
      onProgress?.call(i + 1, items.length);
      await _letThePagePaint();
    }

    return PickedImages(images: images, rejected: rejected);
  }

  /// The bytes of one dropped item.
  ///
  /// The browser carries the bytes inside the dropped file; on desktop the item
  /// only has a path, and reading that gives the same answer. A folder reads as
  /// nothing, and the caller reports it.
  Future<Uint8List?> _readDropped(DropItem item) async {
    try {
      return await item.readAsBytes();
    } on Exception {
      return null;
    }
  }

  Future<Uint8List?> _readBytes(PlatformFile file) async {
    try {
      return await file.readAsBytes();
    } on Exception {
      return null;
    }
  }

  /// Photos taken with the camera, which arrive as JPEG bytes.
  ///
  /// Each gets a distinct name, so a batch of pages does not all claim to be
  /// the same file when the PDF is named after the first photo.
  Future<PickedImages> addCaptures(
    List<Uint8List> photos, {
    ImageLoadProgress? onProgress,
  }) async {
    final DateTime at = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final String stamp =
        '${at.year}${two(at.month)}${two(at.day)}_'
        '${two(at.hour)}${two(at.minute)}${two(at.second)}';

    onProgress?.call(0, photos.length);
    final List<SelectedImage> images = <SelectedImage>[];
    final List<String> rejected = <String>[];
    for (int i = 0; i < photos.length; i++) {
      final String name = 'camera_${stamp}_${i + 1}.jpg';
      final SelectedImage? image = await _toSelected(photos[i], name);
      if (image == null) {
        rejected.add(name);
      } else {
        images.add(image);
      }
      onProgress?.call(i + 1, photos.length);
      await _letThePagePaint();
    }
    return PickedImages(images: images, rejected: rejected);
  }

  /// A photo coming back from the saved draft, rather than from a picker.
  ///
  /// Ids still come from here, so a restored photo and one added afterwards
  /// can never share a key and confuse the reorderable list.
  SelectedImage adopt(
    Uint8List bytes,
    String name,
    int width,
    int height, {
    String? digest,
  }) {
    return SelectedImage(
      id: _nextId++,
      name: name,
      bytes: bytes,
      width: width,
      height: height,
      digest: digest,
    );
  }

  /// Turns a photo a quarter turn clockwise.
  ///
  /// The pixels are re-encoded in a background isolate, so a 12 MP shot does
  /// not freeze the list while it turns, and the result keeps the same id so
  /// the row stays where it is in the reorderable list.
  Future<SelectedImage> rotateQuarterTurn(SelectedImage image) async {
    final RotatedPhoto turned = await runInBackground(
      () => rotatePhotoBytes(image.bytes),
    );
    if (turned.width == 0 || turned.height == 0) {
      return image;
    }
    return SelectedImage(
      id: image.id,
      name: image.name,
      bytes: turned.bytes,
      width: turned.width,
      height: turned.height,
      digest: turned.digest,
    );
  }

  /// One file's journey into the list: right way up, decodable, measured.
  Future<SelectedImage?> _toSelected(Uint8List? raw, String name) async {
    if (raw == null) {
      return null;
    }

    // EXIF rotation lives in metadata, which PDF viewers ignore.
    final PreparedPhoto? prepared = await runInBackground(
      () => preparePhotoBytes(raw),
    );
    if (prepared != null) {
      return _adoptPrepared(prepared, name);
    }

    // HEIC/AVIF and other container formats only the engine understands:
    // transcode once here so the PDF writer gets pixels it can embed.
    final Uint8List? converted = await decodeWithPlatformCodec(raw);
    if (converted == null) {
      return null;
    }
    final PreparedPhoto? ready = await runInBackground(
      () => readyPhotoBytes(converted),
    );
    if (ready == null) {
      return null;
    }
    return _adoptPrepared(ready, name);
  }

  /// Builds a list row from a picture that was prepared elsewhere, such as a
  /// video frame. Ids still come from here, so keys stay unique.
  SelectedImage fromPrepared(PreparedPhoto photo, String name) =>
      _adoptPrepared(photo, name);

  SelectedImage _adoptPrepared(PreparedPhoto photo, String name) {
    return SelectedImage(
      id: _nextId++,
      name: name,
      bytes: photo.bytes,
      width: photo.width,
      height: photo.height,
      digest: photo.digest,
    );
  }

  /// Hands the thread back for a frame on the web, where there are no
  /// isolates and the preparing runs on the page's own thread.
  Future<void> _letThePagePaint() async {
    if (kIsWeb) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }
}
