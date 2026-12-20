/// Opens a saved file with the app the system uses for it: the PDF viewer on
/// a computer or phone. A browser download cannot be reopened, so the web
/// build always answers no.
library;

export 'file_opener_io.dart'
    if (dart.library.js_interop) 'file_opener_web.dart';
