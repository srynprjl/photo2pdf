import 'package:flutter_test/flutter_test.dart';
import 'package:photo2pdf/src/core/video_timing.dart';

void main() {
  group('videoFrameTimes', () {
    test('steps through the video at the chosen interval', () {
      expect(
        videoFrameTimes(durationSeconds: 10, intervalSeconds: 1, maxPages: 25),
        <double>[0, 1, 2, 3, 4, 5, 6, 7, 8, 9],
      );
    });

    test('keeps a part interval at the end', () {
      expect(
        videoFrameTimes(durationSeconds: 2.5, intervalSeconds: 1, maxPages: 25),
        <double>[0, 1, 2],
      );
    });

    test('spreads the times when the limit is lower than the count', () {
      expect(
        videoFrameTimes(durationSeconds: 10, intervalSeconds: 1, maxPages: 2),
        <double>[0, 5],
      );
    });

    test('gives nothing for a clip with no length or a bad choice', () {
      expect(
        videoFrameTimes(durationSeconds: 0, intervalSeconds: 1, maxPages: 25),
        isEmpty,
      );
      expect(
        videoFrameTimes(durationSeconds: 10, intervalSeconds: 1, maxPages: 0),
        isEmpty,
      );
    });
  });

  group('videoFrameName', () {
    test('uses the video name and the time', () {
      expect(videoFrameName('holiday.mp4', 65), 'holiday_01m05s.jpg');
      expect(videoFrameName('clip.MOV', 1.5), 'clip_00m01.5s.jpg');
    });

    test('drops any folder part and copes with a bare name', () {
      expect(videoFrameName('/tmp/a b.mp4', 0), 'a b_00m00s.jpg');
      expect(videoFrameName('', 0), 'video_00m00s.jpg');
    });
  });

  test('reads the length from the ffmpeg report', () {
    expect(
      parseFfmpegDuration('  Duration: 00:01:05.20, start: 0.000000'),
      closeTo(65.2, 1e-9),
    );
    expect(parseFfmpegDuration('no duration here'), isNull);
  });

  test('tells video names from other files', () {
    expect(isVideoName('clip.mp4'), isTrue);
    expect(isVideoName('CLIP.MOV'), isTrue);
    expect(isVideoName('photo.jpg'), isFalse);
    expect(isVideoName('noextension'), isFalse);
  });
}
