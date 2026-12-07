/// Pure helpers for Gmail OTP login + Google Sign-In.
///
/// Kept free of any Flutter/widget code so they are unit-testable
/// without pumping widgets (see test/otp_auth_test.dart).
///
/// The user-facing strings are in Hinglish, matching the rest of the
/// app's login copy for this user.
library;

import '../../api.dart';

/// Simple email-format check for the OTP login form. The backend
/// re-validates; this is only to catch typos before a network call.
bool isValidEmail(String email) {
  final value = email.trim();
  if (value.isEmpty || value.length > 254) return false;
  // One '@', something before it, a dot in the domain part, and no
  // whitespace anywhere.
  final pattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  return pattern.hasMatch(value);
}

/// A 6-digit OTP is exactly six digits, nothing else.
bool isValidOtp(String otp) => RegExp(r'^\d{6}$').hasMatch(otp.trim());

/// User-friendly message for an [ApiException] from the OTP endpoints.
///
/// The backend contract:
///   POST /auth/otp/request -> 503 email_not_configured,
///     429 rate limited, 400 bad email.
///   POST /auth/otp/verify  -> 400 invalid_or_expired_otp.
///   POST /auth/google      -> 503 google_not_configured.
/// The server message is only used as a last resort so the user never
/// sees a raw error code.
String otpErrorMessage(ApiException e) {
  switch (e.statusCode) {
    case 503:
      return 'OTP login abhi setup nahi hua hai — password se login karein.';
    case 429:
      return 'Bahut zyada koshish — thodi der baad try karein.';
    case 400:
      return 'Galat ya expire OTP — dobara check karke try karein.';
    default:
      return e.message.isNotEmpty
          ? e.message
          : 'Kuch galat ho gaya — dobara try karein.';
  }
}

/// User-friendly message for a failure of POST /auth/google.
String googleLoginErrorMessage(ApiException e) {
  if (e.statusCode == 503) {
    return 'Google Sign-In abhi setup nahi hua hai — password ya OTP se login karein.';
  }
  return e.message.isNotEmpty
      ? e.message
      : 'Google login fail ho gaya — dobara try karein.';
}
