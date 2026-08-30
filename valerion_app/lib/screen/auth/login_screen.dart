import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../provider/auth_provider.dart';
import '../../service/api_service.dart';
import '../../service/firebase_auth_service.dart';
import '../../widget/neumorphic_widgets.dart';

/// Firebase Phone Auth entry point. On success the backend issues a session JWT
/// and [AuthProvider] holds it; the app root then routes by role.
///
/// Reconstruction note: the original login flow was a stub (v1 audit 1.6/9.1).
/// This wires the real OTP flow; it needs Firebase Phone provider enabled and a
/// valid google-services.json. In backend dev mode the phone number alone is
/// enough to get a session even without a real OTP.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _auth = FirebaseAuthService();
  final _phoneController = TextEditingController();
  final _otpController = TextEditingController();

  bool _codeSent = false;
  bool _busy = false;
  String? _error;
  String? _verificationId;

  @override
  void dispose() {
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  String get _normalizedPhone {
    var p = _phoneController.text.trim().replaceAll(' ', '');
    if (p.startsWith('0')) p = '+62${p.substring(1)}';
    if (!p.startsWith('+')) p = '+$p';
    return p;
  }

  Future<void> _sendCode() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _auth.verifyPhoneNumber(
        phoneNumber: _normalizedPhone,
        onCodeSent: (id) {
          if (!mounted) return;
          setState(() {
            _verificationId = id;
            _codeSent = true;
            _busy = false;
          });
        },
        onFailed: (msg) {
          if (!mounted) return;
          setState(() {
            _error = msg;
            _busy = false;
          });
        },
        onAutoVerified: (idToken) => _finish(idToken),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal mengirim kode: $e';
        _busy = false;
      });
    }
  }

  Future<void> _verifyCode() async {
    if (_verificationId == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final idToken = await _auth.signInWithSmsCode(
        verificationId: _verificationId!,
        smsCode: _otpController.text.trim(),
      );
      await _finish(idToken);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Kode OTP salah atau kedaluwarsa.';
        _busy = false;
      });
    }
  }

  Future<void> _finish(String firebaseIdToken) async {
    try {
      await context.read<AuthProvider>().registerOrLogin(
            firebaseIdToken: firebaseIdToken,
            phoneNumber: _normalizedPhone,
            firebaseUid: _auth.currentUser?.uid ?? '',
          );
      // The app root (main.dart) reacts to AuthProvider and navigates.
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.message;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Gagal masuk: $e';
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ValerionTheme.softWhite,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.favorite, size: 72, color: ValerionTheme.coralRed),
                const SizedBox(height: 16),
                const Text('Valerion',
                    style: TextStyle(fontSize: 32, fontWeight: FontWeight.bold, color: ValerionTheme.deepTeal)),
                const SizedBox(height: 8),
                const Text('Masuk dengan nomor telepon Anda',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, color: ValerionTheme.mutedText)),
                const SizedBox(height: 32),
                if (!_codeSent) ...[
                  TextField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    style: const TextStyle(fontSize: 20),
                    decoration: ValerionTheme.neumorphicInput(
                        labelText: 'Nomor telepon', hintText: '0812xxxxxxxx'),
                  ),
                  const SizedBox(height: 24),
                  PrimaryGradientButton(
                    label: _busy ? 'MENGIRIM...' : 'KIRIM KODE OTP',
                    height: 64,
                    onPressed: _busy ? null : _sendCode,
                  ),
                ] else ...[
                  TextField(
                    controller: _otpController,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 28, letterSpacing: 8, fontWeight: FontWeight.bold),
                    decoration: ValerionTheme.neumorphicInput(hintText: '______'),
                  ),
                  const SizedBox(height: 24),
                  PrimaryGradientButton(
                    label: _busy ? 'MEMVERIFIKASI...' : 'VERIFIKASI',
                    height: 64,
                    onPressed: _busy ? null : _verifyCode,
                  ),
                  TextButton(
                    onPressed: _busy ? null : () => setState(() => _codeSent = false),
                    child: const Text('Ganti nomor'),
                  ),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: ValerionTheme.coralRed, fontSize: 14)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
