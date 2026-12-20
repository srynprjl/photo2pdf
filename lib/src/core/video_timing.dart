/// The times, in seconds, where a video makes a PDF page.
///
/// Pages start at zero and step by [intervalSeconds]. When that would make
/// more than [maxPages] pages, the times spread evenly over the whole video
/// instead, so a long clip still shows from start to end.
List<double> videoFrameTimes({
  required double durationSeconds,
  required double intervalSeconds,
  required int maxPages,
}) {
  if (durationSeconds <= 0 || intervalSeconds <= 0 || maxPages <= 0) {
    return const <double>[];
  }
  final int fit = (durationSeconds / intervalSeconds).ceil();
  if (fit <= 0) {
    return const <double>[];
  }
  if (fit > maxPages) {
    final double step = durationSeconds / maxPages;
    return <double>[for (int i = 0; i < maxPages; i++) i * step];
  }
  return <double>[for (int i = 0; i < fit; i++) i * intervalSeconds];
}

/// `holiday_00m05s.jpg`: a page named after its video and its time.
String videoFrameName(String videoName, double seconds) {
  final String base = videoName.split(RegExp(r'[\\/]')).last;
  final String stem = base.replaceFirst(RegExp(r'\.[^.]+$'), '').trim();
  final String safe = stem.isEmpty ? 'video' : stem;
  return '${safe}_${videoTimeLabel(seconds)}.jpg';
}

/// `00m05s` or `00m01.5s`, for a time in seconds.
String videoTimeLabel(double seconds) {
  final double safe = seconds < 0 ? 0 : seconds;
  final int whole = safe.floor();
  final int minutes = whole ~/ 60;
  final int rest = whole % 60;
  final double part = safe - whole;
  final String secs = part >= 0.05
      ? (rest + part).toStringAsFixed(1).padLeft(4, '0')
      : rest.toString().padLeft(2, '0');
  return '${minutes.toString().padLeft(2, '0')}m${secs}s';
}

/// Reads `Duration: 00:01:05.20` from ffmpeg's report of a file.
double? parseFfmpegDuration(String text) {
  final RegExpMatch? match = RegExp(r'Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)')
      .firstMatch(text);
  if (match == null) {
    return null;
  }
  final int hours = int.parse(match.group(1)!);
  final int minutes = int.parse(match.group(2)!);
  final double seconds = double.parse(match.group(3)!);
  final double total = hours * 3600 + minutes * 60 + seconds;
  return total > 0 ? total : null;
}

/// The file extensions the app treats as a video.
const List<String> videoExtensions = <String>[
  'mp4',
  'm4v',
  'mov',
  'mkv',
  'webm',
  'avi',
  '3gp',
  'mpg',
  'mpeg',
  'wmv',
  'flv',
  'ogv',
];

bool isVideoName(String name) {
  final String lower = name.toLowerCase();
  final int dot = lower.lastIndexOf('.');
  if (dot < 0 || dot == lower.length - 1) {
    return false;
  }
  return videoExtensions.contains(lower.substring(dot + 1));
}
