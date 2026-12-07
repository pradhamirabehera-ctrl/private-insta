/// Google Sign-In wrapper (google_sign_in v7 API).
///
/// Flow: [signIn] initialises the plugin once, opens Google's own
/// account chooser, and returns the Google **ID token**. The caller
/// sends that token to OUR backend (POST /auth/google), which verifies
/// it against Google and returns the app JWT. The app never verifies
/// tokens itself and never talks to Google's APIs directly.
///
/// Setup requirement (NOT in this repo, must NEVER be fabricated):
/// the real `google-services.json` — downloaded from the user's own
/// Google Cloud Console project — must be placed at
/// `app/android/app/google-services.json`, and `GOOGLE_CLIENT_ID`
/// must be set on the backend. Until then, sign-in fails with a
/// configuration error and [GoogleAuthNotConfigured] is thrown so the
/// UI can say "Google Sign-In abhi setup nahi hua hai" instead of
/// crashing. The setup steps are documented in
/// `docs/otp-google-login-setup.md` (docs agent).
library;

import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

/// The user dismissed the Google account chooser. Not an error —
/// the UI should just stay on the login screen.
class GoogleAuthCancelled implements Exception {}

/// Google Sign-In is not set up yet (no google-services.json / OAuth
/// client on the device, or the plugin has no platform implementation
/// in this build). The UI shows the "not set up yet" message.
class GoogleAuthNotConfigured implements Exception {
  final String detail;
  GoogleAuthNotConfigured([this.detail = '']);
}

/// Thin wrapper around the google_sign_in v7 singleton so the login
/// screen stays free of plugin details (and so the "not configured"
/// mapping lives in one place).
class GoogleAuthService {
  GoogleAuthService({GoogleSignIn? signIn}) : _signIn = signIn ?? GoogleSignIn.instance;

  final GoogleSignIn _signIn;
  bool _initialised = false;

  /// Sign in with Google and return the ID token.
  ///
  /// Throws [GoogleAuthCancelled] if the user backs out of the
  /// account chooser, and [GoogleAuthNotConfigured] when the Google
  /// client is not configured on this device/build (missing
  /// google-services.json, wrong OAuth client, or no plugin).
  Future<String> signIn() async {
    try {
      if (!_initialised) {
        // No serverClientId here: the Android OAuth client id comes
        // from google-services.json. The backend verifies the ID
        // token against its own GOOGLE_CLIENT_ID.
        await _signIn.initialize();
        _initialised = true;
      }
      final account = await _signIn.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw GoogleAuthNotConfigured('Google returned no ID token.');
      }
      return idToken;
    } on GoogleAuthNotConfigured {
      rethrow;
    } on GoogleAuthCancelled {
      rethrow;
    } on GoogleSignInException catch (e) {
      switch (e.code) {
        case GoogleSignInExceptionCode.canceled:
          throw GoogleAuthCancelled();
        case GoogleSignInExceptionCode.clientConfigurationError:
        case GoogleSignInExceptionCode.providerConfigurationError:
          throw GoogleAuthNotConfigured(e.description ?? '');
        case GoogleSignInExceptionCode.interrupted:
        case GoogleSignInExceptionCode.unknownError:
        case GoogleSignInExceptionCode.uiUnavailable:
          // "unknown" from the plugin usually also means the native
          // Google client is missing/misconfigured on this build
          // (e.g. no google-services.json yet). Treat it as
          // not-configured rather than a crash. uiUnavailable means
          // the native sign-in UI could not be shown at all.
          throw GoogleAuthNotConfigured(e.description ?? '');
        default:
          // Any other code (e.g. userMismatch, or codes added in a
          // future plugin version): surface the original error; the
          // login screen's generic catch shows it to the user.
          throw e;
      }
    } on MissingPluginException {
      // No platform implementation (e.g. widget tests, or a build
      // without the plugin) — same "not set up yet" path.
      throw GoogleAuthNotConfigured('Google Sign-In plugin unavailable.');
    } on UnimplementedError {
      // Widget tests (and any build where the platform channel has no
      // implementation) throw this instead of MissingPluginException —
      // same "not set up yet" path, so the user sees the friendly
      // message instead of "Something went wrong: UnimplementedError".
      throw GoogleAuthNotConfigured('Google Sign-In plugin unavailable.');
    }
  }

  /// Sign out of the Google account on this device (best effort).
  /// Used after a failed backend login so the next attempt starts
  /// clean instead of reusing a stale Google session.
  Future<void> signOutQuietly() async {
    try {
      await _signIn.signOut();
    } catch (_) {
      // Never let sign-out failures surface to the user.
    }
  }
}
