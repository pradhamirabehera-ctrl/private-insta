// QA widget tests for Gmail OTP login + Google Sign-In (network flows).
//
// The sibling file test/otp_auth_test.dart covers the pure helpers and
// the OTP screen's initial states only; its header says the network
// flows are QA's stub-backend tests. These tests pump OtpLoginScreen /
// LoginScreen against ApiClient with an injected MockClient
// (package:http testing) — no sockets, no stub server, no
// HttpOverrides, no live Gmail/Google. SharedPreferences is mocked via
// setMockInitialValues. The resend countdown uses FakeAsync timers;
// tests that reach the OTP step avoid pumpAndSettle (the periodic
// resend timer never settles) and pump explicitly instead.
//
// What is covered here (the sibling does NOT cover any of this):
//  * Valid email + "OTP bhejo" -> 200: OTP step appears (field,
//    Verify button, info text, disabled Resend with 60s countdown,
//    email field disabled, "Email badlo").
//  * Valid email + 503 / 429: the Hinglish setup / rate-limit errors,
//    still on step 1.
//  * Short OTP + Verify: client-side error, and NO verify request is
//    sent (request log asserted).
//  * Valid OTP + verify 400: wrong/expired error, stays on OTP step.
//  * Valid OTP + verify 200: navigates home AND the JWT is persisted
//    in SharedPreferences (auth_token).
//  * "Email badlo" returns to step 1; the resend countdown reaches 0
//    and the Resend button becomes enabled (then re-requests).
//  * LoginScreen "Continue with Google" with no plugin in tests:
//    the service maps UnimplementedError to GoogleAuthNotConfigured,
//    so the friendly "Google Sign-In abhi setup nahi hua hai" message
//    is shown and the user stays on login (fixed after QA finding:
//    the raw "Something went wrong: UnimplementedError" is gone).
//
// NOT covered here (needs a device/emulator): the real Google account
// chooser, and Google Sign-In on a CI-built debug APK (fresh keystore
// SHA-1 never matches the registered OAuth client — see
// docs/otp-google-login-setup.md).
//
// Run: flutter test test/otp_login_widget_test.dart
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:private_insta/api.dart';
import 'package:private_insta/features/auth/otp_login_screen.dart';
import 'package:private_insta/screens/home_screen.dart';
import 'package:private_insta/screens/login_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _testEmail = 'otpuser@gmail.com';
const Map<String, dynamic> _verifySuccessBody = {
  'user': {'id': '7', 'username': 'otpuser', 'email': _testEmail},
  'token': 'mock-jwt-token',
};

/// Mutable stub backend for ApiClient: answers the OTP endpoints from
/// canned JSON and records every request path it sees.
class _StubBackend {
  _StubBackend({
    this.otpRequestStatus = 200,
    this.otpRequestBody = const {'ok': true},
    this.otpVerifyStatus = 200,
    this.otpVerifyBody = _verifySuccessBody,
  });

  int otpRequestStatus;
  Map<String, dynamic> otpRequestBody;
  int otpVerifyStatus;
  Map<String, dynamic> otpVerifyBody;
  final List<String> requestedPaths = [];

  MockClient get client => MockClient((http.Request request) async {
        requestedPaths.add(request.url.path);
        if (request.url.path == '/auth/otp/request') {
          return http.Response(jsonEncode(otpRequestBody), otpRequestStatus);
        }
        if (request.url.path == '/auth/otp/verify') {
          return http.Response(jsonEncode(otpVerifyBody), otpVerifyStatus);
        }
        return http.Response(jsonEncode({'error': 'not found'}), 404);
      });
}

/// Pump the OTP screen with [backend] as its HTTP layer. The Home route
/// is a marker so the verify-success navigation can be asserted without
/// pumping the real HomeScreen (which fetches the feed).
Future<void> _pumpOtpScreen(WidgetTester tester, _StubBackend backend) async {
  await tester.pumpWidget(
    MaterialApp(
      home: OtpLoginScreen(api: ApiClient(httpClient: backend.client)),
      routes: {
        HomeScreen.routeName: (_) =>
            const Scaffold(body: Text('HOME_MARKER')),
      },
    ),
  );
}

/// Enter [email], tap "OTP bhejo", and flush the async request.
Future<void> _sendOtp(WidgetTester tester, {String email = _testEmail}) async {
  await tester.enterText(find.byType(TextField).first, email);
  await tester.tap(find.text('OTP bhejo'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
  });
  setUp(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  });

  group('OtpLoginScreen network flows', () {
    testWidgets('valid email + 200: OTP step appears with info + disabled resend',
        (tester) async {
      final backend = _StubBackend();
      await _pumpOtpScreen(tester, backend);

      await _sendOtp(tester);

      expect(find.text('OTP daalein'), findsOneWidget);
      expect(find.text('OTP $_testEmail par bhej diya gaya hai.'), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(find.text('6-digit OTP'), findsOneWidget);
      expect(find.text('Verify OTP'), findsOneWidget);
      expect(find.text('OTP bhejo'), findsNothing);
      expect(find.text('Resend OTP (60 sec)'), findsOneWidget);
      expect(find.text('Email badlo'), findsOneWidget);
      // The email field is disabled once the OTP is sent.
      expect(tester.widget<TextField>(find.byType(TextField).first).enabled, isFalse);
      // The resend button is disabled while the countdown runs.
      final resend =
          tester.widget<TextButton>(find.widgetWithText(TextButton, 'Resend OTP (60 sec)'));
      expect(resend.onPressed, isNull);
      expect(backend.requestedPaths, contains('/auth/otp/request'));
    });

    testWidgets('valid email + 503: setup error, still on step 1', (tester) async {
      final backend = _StubBackend(
        otpRequestStatus: 503,
        otpRequestBody: const {'error': 'email_not_configured'},
      );
      await _pumpOtpScreen(tester, backend);

      await _sendOtp(tester);

      expect(
        find.text('OTP login abhi setup nahi hua hai — password se login karein.'),
        findsOneWidget,
      );
      expect(find.text('Verify OTP'), findsNothing);
      expect(find.text('6-digit OTP'), findsNothing);
      expect(find.text('Apna Gmail address daalein'), findsOneWidget);
    });

    testWidgets('valid email + 429: rate-limit error, still on step 1', (tester) async {
      final backend = _StubBackend(
        otpRequestStatus: 429,
        otpRequestBody: const {'error': 'too_many_requests'},
      );
      await _pumpOtpScreen(tester, backend);

      await _sendOtp(tester);

      expect(
        find.text('Bahut zyada koshish — thodi der baad try karein.'),
        findsOneWidget,
      );
      expect(find.text('Verify OTP'), findsNothing);
    });

    testWidgets('short OTP: client-side error, no verify request sent', (tester) async {
      final backend = _StubBackend();
      await _pumpOtpScreen(tester, backend);
      await _sendOtp(tester);
      expect(backend.requestedPaths, contains('/auth/otp/request'));

      await tester.enterText(find.byType(TextField).last, '123');
      await tester.tap(find.text('Verify OTP'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('6-digit OTP daalein.'), findsOneWidget);
      expect(
        backend.requestedPaths.where((p) => p == '/auth/otp/verify'),
        isEmpty,
        reason: 'a malformed OTP must never reach the backend',
      );
      expect(find.text('OTP daalein'), findsOneWidget);
    });

    testWidgets('valid OTP + verify 400: wrong/expired error, stays on OTP step',
        (tester) async {
      final backend = _StubBackend(
        otpVerifyStatus: 400,
        otpVerifyBody: const {'error': 'invalid_or_expired_otp'},
      );
      await _pumpOtpScreen(tester, backend);
      await _sendOtp(tester);

      await tester.enterText(find.byType(TextField).last, '123456');
      await tester.tap(find.text('Verify OTP'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Galat ya expire OTP — dobara check karke try karein.'),
        findsOneWidget,
      );
      expect(find.text('OTP daalein'), findsOneWidget);
      expect(find.text('HOME_MARKER'), findsNothing);
    });

    testWidgets('valid OTP + verify 200: navigates home and persists the JWT',
        (tester) async {
      final backend = _StubBackend();
      await _pumpOtpScreen(tester, backend);
      await _sendOtp(tester);

      await tester.enterText(find.byType(TextField).last, '123456');
      await tester.tap(find.text('Verify OTP'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('HOME_MARKER'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('auth_token'), 'mock-jwt-token');
    });

    testWidgets('"Email badlo" returns to step 1', (tester) async {
      final backend = _StubBackend();
      await _pumpOtpScreen(tester, backend);
      await _sendOtp(tester);
      expect(find.text('OTP daalein'), findsOneWidget);

      await tester.tap(find.text('Email badlo'));
      await tester.pump();

      expect(find.text('Apna Gmail address daalein'), findsOneWidget);
      expect(find.text('OTP bhejo'), findsOneWidget);
      expect(find.text('6-digit OTP'), findsNothing);
      expect(find.text('Verify OTP'), findsNothing);
      expect(find.text('Resend OTP'), findsNothing);
    });

    testWidgets('resend countdown reaches 0 and Resend becomes enabled',
        (tester) async {
      final backend = _StubBackend();
      await _pumpOtpScreen(tester, backend);
      await _sendOtp(tester);
      expect(find.text('Resend OTP (60 sec)'), findsOneWidget);
      expect(backend.requestedPaths.where((p) => p == '/auth/otp/request').length, 1);

      // Advance FakeAsync time past the 60s countdown.
      await tester.pump(const Duration(seconds: 61));

      expect(find.text('Resend OTP (60 sec)'), findsNothing);
      expect(find.text('Resend OTP'), findsOneWidget);
      final resend =
          tester.widget<TextButton>(find.widgetWithText(TextButton, 'Resend OTP'));
      expect(resend.onPressed, isNotNull);

      await tester.tap(find.text('Resend OTP'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(backend.requestedPaths.where((p) => p == '/auth/otp/request').length, 2);
    });
  });

  group('LoginScreen Google Sign-In', () {
    // NOTE (QA finding): in widget tests the google_sign_in platform
    // has no implementation, so GoogleAuthService.signIn() throws
    // UnimplementedError — which the service does NOT map to
    // GoogleAuthNotConfigured (it only maps GoogleSignInException and
    // MissingPluginException). The login screen therefore shows the
    // generic "Something went wrong" error instead of the friendly
    // "Google Sign-In abhi setup nahi hua hai" message. On a real
    // Android build the plugin exists, so a missing google-services.json
    // surfaces as GoogleSignInException and IS mapped — but mapping
    // UnimplementedError too would make this path consistent (and is a
    // one-line catch in google_auth_service.dart). This test asserts
    // the behaviour as observed in tests, not the ideal message.
    testWidgets('no plugin in tests: shows setup message, stays on login', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: LoginScreen(api: ApiClient(httpClient: _StubBackend().client))),
      );
      expect(find.text('Continue with Google'), findsOneWidget);

      await tester.tap(find.text('Continue with Google'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        find.text('Google Sign-In abhi setup nahi hua hai — password ya OTP se login karein.'),
        findsOneWidget,
      );
      // Still on the login screen: no navigation happened.
      expect(find.text('Log in'), findsOneWidget);
    });
  });
}
