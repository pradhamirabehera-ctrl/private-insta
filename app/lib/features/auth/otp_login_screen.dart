/// Gmail OTP login screen (passwordless login).
///
/// Step 1 — the user enters their Gmail address and taps "OTP bhejo".
/// The backend (POST /auth/otp/request) emails a 6-digit OTP.
/// Step 2 — the user enters the OTP and taps "Verify". On success the
/// backend (POST /auth/otp/verify) returns the same JWT as a password
/// login, the session is stored by [ApiClient], and the user lands on
/// the normal home/feed — no extra onboarding.
///
/// New accounts are created by the backend when the email is unknown;
/// existing accounts sign in with the same email. The password login
/// and demo accounts are untouched.
///
/// Error copy is Hinglish (see [otpErrorMessage]). A "Resend OTP"
/// button appears after a 60-second countdown.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../screens/home_screen.dart';
import 'otp_auth.dart';

class OtpLoginScreen extends StatefulWidget {
  const OtpLoginScreen({super.key, required this.api});

  static const String routeName = '/otp-login';

  final ApiClient api;

  @override
  State<OtpLoginScreen> createState() => _OtpLoginScreenState();
}

class _OtpLoginScreenState extends State<OtpLoginScreen> {
  final _emailController = TextEditingController();
  final _otpController = TextEditingController();

  bool _otpSent = false;
  bool _isLoading = false;
  String? _error;
  String? _info;

  // Resend countdown (seconds left). 0 = resend allowed.
  int _resendIn = 0;
  Timer? _resendTimer;

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  void _startResendCountdown() {
    _resendTimer?.cancel();
    setState(() => _resendIn = 60);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendIn <= 1) {
        timer.cancel();
        setState(() => _resendIn = 0);
      } else {
        setState(() => _resendIn -= 1);
      }
    });
  }

  Future<void> _requestOtp() async {
    final email = _emailController.text.trim();
    if (!isValidEmail(email)) {
      setState(() => _error = 'Sahi Gmail address daalein.');
      return;
    }
    setState(() {
      _isLoading = true;
      _error = null;
      _info = null;
    });
    try {
      await widget.api.requestOtp(email: email);
      if (!mounted) return;
      setState(() {
        _otpSent = true;
        _info = 'OTP $email par bhej diya gaya hai.';
      });
      _startResendCountdown();
    } on ApiException catch (e) {
      setState(() => _error = otpErrorMessage(e));
    } catch (e) {
      setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _verifyOtp() async {
    final email = _emailController.text.trim();
    final otp = _otpController.text.trim();
    if (!isValidOtp(otp)) {
      setState(() => _error = '6-digit OTP daalein.');
      return;
    }
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      await widget.api.verifyOtp(email: email, otp: otp);
      if (!mounted) return;
      Navigator.of(context).pushReplacementNamed(HomeScreen.routeName);
    } on ApiException catch (e) {
      setState(() => _error = otpErrorMessage(e));
    } catch (e) {
      setState(() => _error = 'Something went wrong: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Gmail OTP se login')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.mail_outline, size: 64),
                const SizedBox(height: 16),
                Text(
                  _otpSent ? 'OTP daalein' : 'Apna Gmail address daalein',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                const SizedBox(height: 8),
                Text(
                  _otpSent
                      ? '6-digit OTP aapke Gmail par bheja gaya hai. '
                          'Spam folder bhi check karein.'
                      : 'Aapke Gmail par 6-digit OTP bheja jayega. '
                          'Password ki zaroorat nahi.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                const SizedBox(height: 32),
                TextField(
                  controller: _emailController,
                  enabled: !_otpSent,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _otpSent ? null : _requestOtp(),
                  decoration: const InputDecoration(
                    labelText: 'Gmail address',
                    hintText: 'example@gmail.com',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_otpSent) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: _otpController,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    maxLength: 6,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onSubmitted: (_) => _verifyOtp(),
                    decoration: const InputDecoration(
                      labelText: '6-digit OTP',
                      border: OutlineInputBorder(),
                      counterText: '',
                    ),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                if (_info != null) ...[
                  const SizedBox(height: 16),
                  Text(_info!),
                ],
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: _isLoading
                      ? null
                      : (_otpSent ? _verifyOtp : _requestOtp),
                  child: _isLoading
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(_otpSent ? 'Verify OTP' : 'OTP bhejo'),
                ),
                if (_otpSent) ...[
                  const SizedBox(height: 16),
                  TextButton(
                    onPressed: (_isLoading || _resendIn > 0) ? null : _requestOtp,
                    child: Text(
                      _resendIn > 0
                          ? 'Resend OTP ($_resendIn sec)'
                          : 'Resend OTP',
                    ),
                  ),
                  TextButton(
                    onPressed: _isLoading
                        ? null
                        : () => setState(() {
                              _otpSent = false;
                              _otpController.clear();
                              _error = null;
                              _info = null;
                              _resendTimer?.cancel();
                              _resendIn = 0;
                            }),
                    child: const Text('Email badlo'),
                  ),
                ],
                const SizedBox(height: 16),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Password se login karein'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
