import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../provider/auth_provider.dart';
import '../../service/api_service.dart';
import '../../service/firebase_auth_service.dart';
import '../../widget/neumorphic_widgets.dart';

/// Firebase Phone Auth entry point. On success the backend issues a session JWT
/// (POST /api/v1/auth/register) and [AuthProvider] holds it; the app root then
/// routes by role.
///
/// For local testing without real SMS, configure a fixed test number + OTP in
/// Firebase Console (Authentication > Sign-in method > Phone > Phone numbers
/// for testing) — no code change is needed here for that to work. In backend
/// dev mode (no Firebase Admin credentials configured — see
/// backend/internal/config/firebase.go) the phone number alone is enough to
/// get a session even without a real Firebase project.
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
  String? _notice;
  String? _verificationId;
  int? _resendToken;

  Timer? _cooldownTimer;
  int _resendSeconds = 0;

  /// True when the notice came from an ended session, so it is styled as an
  /// explanation (larger, darker) rather than a quiet hint.
  bool _noticeIsSessionEnd = false;

  @override
  void initState() {
    super.initState();
    // A session that was ended by the app (expired and unrefreshable) leaves a
    // one-shot reason in AuthProvider. Read it here because the router only
    // sees `isLoggedIn` flip to false; without this the patient lands on an
    // empty login form with no explanation (K-07 B3).
    final auth = context.read<AuthProvider>();
    final reason = auth.sessionEndedReason;
    if (reason != null) {
      _notice = reason;
      _noticeIsSessionEnd = true;
      // Consume after the first frame: notifying a listener during initState
      // would rebuild the app root mid-mount.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) auth.clearSessionEndedReason();
      });
    }
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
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

  /// Client-side sanity check before even calling Firebase — E.164-ish: a
  /// leading '+' and 9-15 digits. Firebase's own `invalid-phone-number` is
  /// still the backstop (see [describeFirebaseAuthError]) for anything this
  /// misses (e.g. a validly-shaped but non-existent number).
  bool get _isValidPhone => RegExp(r'^\+\d{9,15}$').hasMatch(_normalizedPhone);

  void _startResendCooldown() {
    _cooldownTimer?.cancel();
    setState(() => _resendSeconds = 60);
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() {
        _resendSeconds--;
        if (_resendSeconds <= 0) t.cancel();
      });
    });
  }

  Future<void> _sendCode({bool isResend = false}) async {
    if (!isResend && !_isValidPhone) {
      setState(() => _error =
          'Format nomor telepon tidak valid. Gunakan format 08xx atau +62xx.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
      _noticeIsSessionEnd = false;
    });
    try {
      await _auth.verifyPhoneNumber(
        phoneNumber: _normalizedPhone,
        forceResendingToken: isResend ? _resendToken : null,
        onCodeSent: (id, resendToken) {
          if (!mounted) return;
          setState(() {
            _verificationId = id;
            _resendToken = resendToken;
            _codeSent = true;
            _busy = false;
          });
          _startResendCooldown();
        },
        onFailed: (msg) {
          if (!mounted) return;
          setState(() {
            _error = msg;
            _busy = false;
          });
        },
        onAutoVerified: (idToken) => _finish(idToken),
        onAutoRetrievalTimeout: (_) {
          if (!mounted) return;
          setState(() => _notice =
              'Deteksi otomatis kode berakhir. Masukkan kode OTP secara manual, atau kirim ulang.');
        },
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
      _notice = null;
      _noticeIsSessionEnd = false;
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
        _error = describeFirebaseAuthError(e);
        _busy = false;
      });
    }
  }

  void _changeNumber() {
    _cooldownTimer?.cancel();
    setState(() {
      _codeSent = false;
      _verificationId = null;
      _resendToken = null;
      _resendSeconds = 0;
      _error = null;
      _notice = null;
      _noticeIsSessionEnd = false;
      _otpController.clear();
    });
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
      backgroundColor: ValerionTheme.white,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Shield + heart logo from the mockup (icon composition, no
                // asset file needed).
                const SizedBox(
                  width: 120,
                  height: 120,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Icon(Icons.shield,
                          size: 120, color: ValerionTheme.refNavy),
                      Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Icon(Icons.favorite,
                            size: 52, color: ValerionTheme.refCoral),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text('Selamat Datang di\nValerion',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 30,
                        height: 1.2,
                        fontWeight: FontWeight.bold,
                        color: ValerionTheme.darkText)),
                const SizedBox(height: 8),
                const Text('Pendamping kesehatan jantung Anda',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 16, color: ValerionTheme.mutedText)),
                const SizedBox(height: 32),
                if (!_codeSent) ...[
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Masukkan Nomor HP Anda',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: ValerionTheme.darkText)),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: ValerionTheme.softShadow,
                    ),
                    child: TextField(
                      controller: _phoneController,
                      keyboardType: TextInputType.phone,
                      style: const TextStyle(
                          fontSize: 20, color: ValerionTheme.darkText),
                      decoration: ValerionTheme.neumorphicInput(
                          hintText: '812 3456 7890'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('Kami akan mengirim kode verifikasi ke nomor ini',
                      style: TextStyle(
                          fontSize: 15, color: ValerionTheme.mutedText)),
                  const SizedBox(height: 20),
                  PrimaryGradientButton(
                    label: _busy ? 'MENGIRIM...' : 'KIRIM KODE OTP',
                    height: 64,
                    color: ValerionTheme.otpBlue,
                    onPressed: _busy ? null : () => _sendCode(),
                  ),
                ] else ...[
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Masukkan Kode OTP',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: ValerionTheme.darkText)),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: ValerionTheme.softShadow,
                    ),
                    child: TextField(
                      controller: _otpController,
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 28,
                          letterSpacing: 8,
                          fontWeight: FontWeight.bold,
                          color: ValerionTheme.darkText),
                      decoration:
                          ValerionTheme.neumorphicInput(hintText: '______'),
                    ),
                  ),
                  const SizedBox(height: 20),
                  PrimaryGradientButton(
                    label: _busy ? 'MEMVERIFIKASI...' : 'VERIFIKASI',
                    height: 64,
                    color: ValerionTheme.otpBlue,
                    onPressed: _busy ? null : _verifyCode,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      TextButton(
                        onPressed: _busy ? null : _changeNumber,
                        child: const Text('Ganti nomor'),
                      ),
                      TextButton(
                        onPressed: (_busy || _resendSeconds > 0)
                            ? null
                            : () => _sendCode(isResend: true),
                        child: Text(_resendSeconds > 0
                            ? 'Kirim ulang (${_resendSeconds}s)'
                            : 'Kirim Ulang Kode'),
                      ),
                    ],
                  ),
                ],
                if (_notice != null) ...[
                  const SizedBox(height: 16),
                  Text(_notice!,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: _noticeIsSessionEnd
                              ? ValerionTheme.coralRedDark
                              : ValerionTheme.mutedText,
                          fontSize: _noticeIsSessionEnd ? 16 : 13,
                          height: 1.4)),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: ValerionTheme.coralRedDark, fontSize: 14)),
                ],
                const SizedBox(height: 32),
                const Text(
                    'Dengan melanjutkan, Anda menyetujui\nSyarat & Ketentuan dan Kebijakan Privasi',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 13, color: ValerionTheme.mutedText)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
