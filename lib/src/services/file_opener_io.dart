import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException, PlatformException;
import 'package:url_launcher/url_launcher.dart';

import '../core/platform_info.dart';

/// Handled in MainActivity: opens a content URI with ACTION_VIEW and a read
/// grant, so the viewer can read a file the app saved.
const MethodChannel _channel = MethodChannel('photo2pdf/open');

/// Asks the system to open a saved PDF with its usual viewer.
///
/// Returns `false` when no viewer took the file.
Future<bool> openSavedFile(String path) async {
  if (path.isEmpty) return false;

  if (isPhoneOS) {
    try {
      final bool? opened = await _channel.invokeMethod<bool>(
        'open',
        <String, Object>{'uri': path},
      );
      return opened ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  try {
    // A computer takes a file path; Uri.file turns it into the `file://` URL
    // the desktop launcher expects.
    return await launchUrl(Uri.file(path), mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}
