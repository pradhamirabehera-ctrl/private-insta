/// Deep-link handling for the Instagram OAuth return.
///
/// After the user authorises on Instagram, the backend redirects to
/// `privateinsta://instagram-connected?status=ok|error` (see
/// AndroidManifest.xml's intent-filter). `app_links` delivers that URI
/// to the app — either while it is running or as the initial link on a
/// cold start.
///
/// [init] is called once from `main.dart` (AuthGate) so the listener
/// exists for the whole session. Screens that care — currently
/// [InstagramConnectScreen] — listen to [latestLink] and react:
/// `status=ok` refreshes GET /instagram/me, `status=error` shows the
/// error. The manual "I've connected — check status" button on the
/// Connect screen is the fallback if a link is ever missed.
import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

class InstagramDeepLink {
  InstagramDeepLink._();

  /// The most recent `privateinsta://instagram-connected` link, if
  /// any. Cleared after a screen consumes it.
  static final ValueNotifier<Uri?> latestLink = ValueNotifier<Uri?>(null);

  static bool _initialized = false;
  static StreamSubscription<Uri>? _subscription;

  static Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    final appLinks = AppLinks();
    try {
      final initial = await appLinks.getInitialLink();
      if (initial != null && _isInstagramLink(initial)) {
        latestLink.value = initial;
      }
    } catch (_) {
      // getInitialLink is best-effort; the manual refresh button
      // covers a missed link.
    }
    _subscription = appLinks.uriLinkStream.listen(
      (uri) {
        if (_isInstagramLink(uri)) latestLink.value = uri;
      },
      onError: (_) {},
    );
  }

  static bool _isInstagramLink(Uri uri) =>
      uri.scheme == 'privateinsta' && uri.host == 'instagram-connected';

  /// For tests / disposal only; the app never calls this.
  @visibleForTesting
  static Future<void> resetForTest() async {
    await _subscription?.cancel();
    _subscription = null;
    _initialized = false;
    latestLink.value = null;
  }
}
