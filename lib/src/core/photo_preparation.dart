import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'photo_info.dart';
import 'photo_normalizer.dart';

/// A photo made ready for the list: right way up, measured and keyed.
///
/// The heavy part of adding a photo is a JPEG decode and re-encode when the
/// camera stored it sideways. This runs on a background isolate so the list
/// keeps painting and the loading bar moves.
class PreparedPhoto {
  const PreparedPhoto({
    required this.bytes,
    required this.width,
    required this.height,
    required this.digest,
  });

  final Uint8List bytes;
  final int width;
  final int height;

  /// Short content key, used as the file name in the saved draft.
  final String digest;
}

/// Short content key for a photo, used as its file name in the draft folder.
String draftDigest(Uint8List bytes) =>
    sha1.convert(bytes).toString().substring(0, 24);

/// Prepares bytes that came from a picker or a drop. Returns `null` when
/// nothing here can read them, so the caller can try the platform codec.
PreparedPhoto? preparePhotoBytes(Uint8List raw) {
  final Uint8List bytes = bakeJpegOrientation(raw);
  final PhotoInfo? info = readPhotoInfo(bytes);
  if (info == null) {
    return null;
  }
  return PreparedPhoto(
    bytes: bytes,
    width: info.width,
    height: info.height,
    digest: draftDigest(bytes),
  );
}

/// Measures and keys bytes the platform codec has already decoded.
PreparedPhoto? readyPhotoBytes(Uint8List bytes) {
  final PhotoInfo? info = readPhotoInfo(bytes);
  if (info == null) {
    return null;
  }
  return PreparedPhoto(
    bytes: bytes,
    width: info.width,
    height: info.height,
    digest: draftDigest(bytes),
  );
}

/// Prepares a batch of pictures in one background job, so a run of video
/// frames pays for one isolate instead of one each.
List<PreparedPhoto?> preparePhotoList(List<Uint8List> items) {
  return <PreparedPhoto?>[
    for (final Uint8List item in items) preparePhotoBytes(item),
  ];
}

/// The result of turning a photo a quarter turn, with its new measurements.
typedef RotatedPhoto = ({
  Uint8List bytes,
  int width,
  int height,
  String digest,
});

/// Turns a photo a quarter turn clockwise and measures the result.
RotatedPhoto rotatePhotoBytes(Uint8List bytes) {
  final Uint8List turned = rotateQuarterTurnBytes(bytes);
  final PhotoInfo? info = readPhotoInfo(turned);
  return (
    bytes: turned,
    width: info?.width ?? 0,
    height: info?.height ?? 0,
    digest: draftDigest(turned),
  );
}
