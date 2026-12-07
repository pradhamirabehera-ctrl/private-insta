// Unit + widget tests for Gmail OTP login + Google Sign-In.
//
// The pure helpers (email/OTP validation, error messages) are tested
// without any network. The widget tests only pump the OTP screen's
// initial states — pressing "OTP bhejo" / "Verify OTP" would hit the
// backend, so those flows are covered by the QA agent's stub-backend
// tests instead. No live Gmail/Google is ever used here.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_insta/api.dart';
import 'package:private_insta/features/auth/otp_auth.dart';
import 'package:private_insta/features/auth/otp_login_screen.dart';
import 'package:private_insta/screens/login_screen.dart';

void main() {
  group('isValidEmail', () {
    test('accepts normal Gmail addresses', () {
      expect(isValidEmail('user@gmail.com'), isTrue);
      expect(isValidEmail('first.last+tag@gmail.com'), isTrue);
    });

    test('rejects missing @ / domain / spaces', () {
      expect(isValidEmail(''), isFalse);
      expect(isValidEmail('plainaddress'), isFalse);
      expect(isValidEmail('user@'), isFalse);
      expect(isValidEmail('user@gmail'), isFalse);
      expect(isValidEmail('user @gmail.com'), isFalse);
      expect(isValidEmail('user@gmail .com'), isFalse);
    });
  });

  group('isValidOtp', () {
    test('accepts exactly six digits', () {
      expect(isValidOtp('123456'), isTrue);
      expect(isValidOtp(' 123456 '), isTrue);
    });

    test('rejects anything else', () {
      expect(isValidOtp('12345'), isFalse);
      expect(isValidOtp('1234567'), isFalse);
      expect(isValidOtp('12345a'), isFalse);
      expect(isValidOtp(''), isFalse);
    });
  });

  group('otpErrorMessage', () {
    test('503 -> setup-not-done message', () {
      expect(
        otpErrorMessage(ApiException('email_not_configured', 503)),
        contains('setup nahi hua'),
      );
    });

    test('429 -> too-many-attempts message', () {
      expect(
        otpErrorMessage(ApiException('rate limited', 429)),
        contains('Bahut zyada koshish'),
      );
    });

    test('400 -> wrong/expired OTP message', () {
      expect(
        otpErrorMessage(ApiException('invalid_or_expired_otp', 400)),
        contains('Galat ya expire OTP'),
      );
    });

    test('other status -> falls back to the server message', () {
      expect(
        otpErrorMessage(ApiException('boom', 500)),
        'boom',
      );
    });
  });

  group('googleLoginErrorMessage', () {
    test('503 -> setup-not-done message', () {
      expect(
        googleLoginErrorMessage(ApiException('google_not_configured', 503)),
        contains('setup nahi hua'),
      );
    });
  });

  group('OtpLoginScreen widget', () {
    testWidgets('step 1: email field + OTP bhejo button, no OTP field yet',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: OtpLoginScreen(api: ApiClient())),
      );
      expect(find.text('Apna Gmail address daalein'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('OTP bhejo'), findsOneWidget);
      expect(find.text('Verify OTP'), findsNothing);
      expect(find.text('Resend OTP'), findsNothing);
    });

    testWidgets('invalid email: shows validation error, no request made',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: OtpLoginScreen(api: ApiClient())),
      );
      await tester.enterText(find.byType(TextField), 'not-an-email');
      await tester.tap(find.text('OTP bhejo'));
      await tester.pump();
      expect(find.text('Sahi Gmail address daalein.'), findsOneWidget);
      // Still on step 1: no OTP field appeared.
      expect(find.text('Verify OTP'), findsNothing);
    });

    testWidgets('empty OTP field hidden until OTP is sent', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: OtpLoginScreen(api: ApiClient())),
      );
      expect(find.text('6-digit OTP'), findsNothing);
      expect(find.text('Password se login karein'), findsOneWidget);
    });
  });

  group('LoginScreen widget', () {
    testWidgets('shows password login + OTP + Google choices', (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: LoginScreen(api: ApiClient())),
      );
      // Existing password login is untouched.
      expect(find.text('Log in'), findsOneWidget);
      expect(find.text('Password'), findsOneWidget);
      // New choices below the divider.
      expect(find.text('ya'), findsOneWidget);
      expect(find.text('Gmail OTP se login'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
    });

    testWidgets('OTP button opens the OTP screen', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(api: ApiClient()),
          routes: {
            OtpLoginScreen.routeName: (_) =>
                OtpLoginScreen(api: ApiClient()),
          },
        ),
      );
      await tester.tap(find.text('Gmail OTP se login'));
      await tester.pumpAndSettle();
      expect(find.text('Apna Gmail address daalein'), findsOneWidget);
    });
  });
}
