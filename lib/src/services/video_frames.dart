/// Reads still pictures out of a video.
///
/// A computer uses ffmpeg, a phone uses the system media reader, and a
/// browser draws the video onto a canvas. Each platform has its own file, and
/// all three answer the same two questions: how long is it, and what does it
/// look like at this second.
library;

export 'video_frames_io.dart'
    if (dart.library.js_interop) 'video_frames_web.dart';
