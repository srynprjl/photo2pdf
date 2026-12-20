import '../core/platform_info.dart';

/// The folder name used inside the shared Downloads folder on Android.
const String androidSaveFolder = 'Photo2PDF';

/// Where the finished PDF goes.
class SaveLocation {
  const SaveLocation({this.folder, this.askEveryTime = false});

  /// Absolute folder on desktop, or `null` for the platform default.
  ///
  /// Android ignores it: a phone app can only write into the shared
  /// `Downloads/Photo2PDF` folder without asking, or use a system dialog.
  /// The browser ignores it too: a web page cannot choose a folder, so every
  /// PDF is a download.
  final String? folder;

  /// Show the system file dialog for every PDF instead of writing straight to
  /// [folder].
  final bool askEveryTime;

  SaveLocation copyWith({String? folder, bool? askEveryTime}) {
    return SaveLocation(
      folder: folder ?? this.folder,
      askEveryTime: askEveryTime ?? this.askEveryTime,
    );
  }

  /// Drops a custom folder and goes back to the platform default.
  SaveLocation resetFolder() {
    return SaveLocation(askEveryTime: askEveryTime);
  }
}

/// `~/Downloads/Photo2PDF`, or `~/Documents/Photo2PDF` when there is no
/// Downloads folder.
String defaultSaveFolderFor(
  String home, {
  required bool hasDownloads,
  String separator = '/',
}) {
  final String base = hasDownloads ? 'Downloads' : 'Documents';
  return <String>[home, base, androidSaveFolder].join(separator);
}

/// The default folder on this machine.
String defaultSaveFolder() {
  final FolderInfo info = folderInfo();
  return defaultSaveFolderFor(
    info.home,
    hasDownloads: info.hasDownloads,
    separator: info.separator,
  );
}

/// A path in [directory] that is not taken yet: `scan.pdf`, then `scan (2).pdf`.
///
/// [isTaken] answers whether the name is in use; the caller owns the file
/// system, so this stays free of `dart:io` and runs in a browser too.
String freeFilePath(
  String directory,
  String fileName, {
  required bool Function(String path) isTaken,
}) {
  final String separator = directory.endsWith('/')
      ? '/'
      : folderInfo().separator;
  final String prefix = directory.endsWith(separator) || directory.endsWith('/')
      ? directory
      : '$directory$separator';
  final Match? extension = RegExp(r'\.[^./\\]+$').firstMatch(fileName);
  final String stem = extension == null
      ? fileName
      : fileName.substring(0, extension.start);
  final String suffix = extension?.group(0) ?? '';

  String candidate = '$prefix$fileName';
  // Bounded so a broken "is it taken" answer can never spin forever.
  for (int counter = 2; counter < 1000 && isTaken(candidate); counter++) {
    candidate = '$prefix$stem ($counter)$suffix';
  }
  return candidate;
}

/// `holiday`: the folder that holds the photos of `holiday.pdf`, safe for every
/// file system.
String pdfFolderName(String sourceName) {
  final String stem = sourceName.replaceFirst(
    RegExp(r'\.pdf$', caseSensitive: false),
    '',
  );
  final String safe = stem.replaceAll(RegExp(r'[^A-Za-z0-9 _.-]'), '_').trim();
  return safe.isEmpty || safe == '.' || safe == '..' ? 'pages' : safe;
}

/// The file name a person typed, made safe for every file system: no path
/// parts, no reserved characters, and a single `.pdf` suffix. Returns `''`
/// when nothing usable is left.
String cleanPdfStem(String input) {
  String stem = input.trim();
  if (stem.toLowerCase().endsWith('.pdf')) {
    stem = stem.substring(0, stem.length - 4);
  }
  stem = stem
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  // A name made only of dots would be a hidden file, or `..`.
  if (stem.replaceAll('.', '').isEmpty) return '';
  return stem;
}

/// `1.jpg`, `2.jpg`: one photo per page, numbered in the order they are saved,
/// so a folder of pages reads as a sequence.
String pageFileName(int number) => '$number.jpg';

/// Shortens an absolute path so it fits in a snackbar: `~/Downloads/x.pdf`.
String prettyPath(String path, {String? home}) {
  final String prefix = home ?? folderInfo().home;
  if (prefix.isEmpty || !path.startsWith(prefix)) {
    return path;
  }
  if (path.length == prefix.length) {
    return '~';
  }
  return '~${path.substring(prefix.length)}';
}

/// One line describing where the next PDF will land.
String saveLocationLabel(SaveLocation location, {bool? android}) {
  if (location.askEveryTime) {
    return 'Ask every time';
  }
  final bool onAndroid = android ?? isPhoneOS;
  if (onAndroid) {
    return 'Downloads/$androidSaveFolder';
  }
  if (isWeb) {
    // Read as "Saves to …", so it starts in lower case.
    return 'your downloads folder';
  }
  return prettyPath(location.folder ?? defaultSaveFolder());
}
