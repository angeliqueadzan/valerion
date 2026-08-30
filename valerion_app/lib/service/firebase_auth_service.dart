import 'package:firebase_auth/firebase_auth.dart';

/// Wraps Firebase Phone Auth. The backend then verifies the resulting Firebase
/// ID token and issues its own session JWT (AGENTS.md auth flow).
///
/// NOTE (v1 audit 1.6 / 9.1): the original client-side phone-auth flow was a
/// stub. This reconstruction wires the real `verifyPhoneNumber` /
/// `signInWithCredential` calls; end-to-end OTP still needs a Firebase project
/// with Phone provider enabled and a valid `google-services.json`.
class FirebaseAuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  User? get currentUser => _auth.currentUser;

  /// Starts phone verification. On Android the SMS code is often auto-retrieved,
  /// in which case [onAutoVerified] fires with a ready ID token.
  Future<void> verifyPhoneNumber({
    required String phoneNumber,
    required void Function(String verificationId) onCodeSent,
    required void Function(String message) onFailed,
    void Function(String idToken)? onAutoVerified,
  }) async {
    await _auth.verifyPhoneNumber(
      phoneNumber: phoneNumber,
      timeout: const Duration(seconds: 60),
      verificationCompleted: (PhoneAuthCredential credential) async {
        try {
          final cred = await _auth.signInWithCredential(credential);
          final token = await cred.user?.getIdToken();
          if (token != null) onAutoVerified?.call(token);
        } catch (e) {
          onFailed(e.toString());
        }
      },
      verificationFailed: (FirebaseAuthException e) {
        onFailed(e.message ?? 'Verifikasi nomor gagal.');
      },
      codeSent: (String verificationId, int? resendToken) {
        onCodeSent(verificationId);
      },
      codeAutoRetrievalTimeout: (String verificationId) {},
    );
  }

  /// Completes sign-in with the manually entered SMS code and returns the
  /// Firebase ID token to hand to the backend.
  Future<String> signInWithSmsCode({
    required String verificationId,
    required String smsCode,
  }) async {
    final credential = PhoneAuthProvider.credential(
      verificationId: verificationId,
      smsCode: smsCode,
    );
    final result = await _auth.signInWithCredential(credential);
    final token = await result.user?.getIdToken();
    if (token == null) {
      throw FirebaseAuthException(code: 'no-id-token', message: 'Gagal mendapat token.');
    }
    return token;
  }

  Future<String?> currentIdToken({bool forceRefresh = false}) async {
    return _auth.currentUser?.getIdToken(forceRefresh);
  }

  Future<void> signOut() => _auth.signOut();
}
