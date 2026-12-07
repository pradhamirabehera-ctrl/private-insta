/// "Share to Instagram" via the Android native share sheet.
///
/// `share_plus` is deliberately NOT added as a dependency: the app
/// already ships `url_launcher`, and a share sheet for a text link
/// needs only a tiny platform channel. `MainActivity` handles the
/// `private_insta/share` channel with a plain `ACTION_SEND` intent,
/// so the system chooser appears and the user picks Instagram (or any
/// other app) themselves. Direct publishing to Instagram is out of
/// scope — it needs the Content Publishing API + App Review, and only
/// works for Business accounts.
///
/// Returns true when the share sheet was shown, false when sharing is
/// unavailable on this device (caller shows a fallback message).
import 'package:flutter/services.dart';

class InstagramShare {
  InstagramShare._();

  static const MethodChannel _channel = MethodChannel('private_insta/share');

  /// Share [text] (usually a post caption + permalink) through the
  /// Android share sheet.
  static Future<bool> shareText(String text) async {
    try {
      final shown = await _channel.invokeMethod<bool>(
        'shareText',
        <String, dynamic>{'text': text},
      );
      return shown ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
