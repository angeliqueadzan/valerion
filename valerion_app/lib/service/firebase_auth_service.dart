import 'package:firebase_auth/firebase_auth.dart';

/// Wraps Firebase Phone Auth. The backend then verifies the resulting Firebase
/// ID token and issues its own session JWT — see
/// backend/internal/service/auth_service.go `RegisterOrLogin`, called via
/// `POST /api/v1/auth/register` with `{firebase_id_token, phone_number,
/// firebase_uid}` (AuthProvider.registerOrLogin).
///
/// For local testing without real SMS, configure fixed test numbers + OTPs in
/// Firebase Console under Authentication > Sign-in method > Phone > Phone
/// numbers for testing — this class needs no special-casing for those; the
/// SDK short-circuits real delivery for a matching number transparently.
class FirebaseAuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;

  User? get currentUser => _auth.currentUser;

  /// Starts (or, with [forceResendingToken], resends) phone verification.
  ///
  /// - [onAutoVerified] fires when Android auto-retrieves the SMS and signs in
  ///   without the user typing anything.
  /// - [onCodeSent] fires once the SMS has been dispatched. Both the
  ///   `verificationId` and the (nullable) resend token must be kept by the
  ///   caller: the token is required to force a resend before Firebase's own
  ///   cooldown would otherwise allow one.
  /// - [onAutoRetrievalTimeout] fires when the auto-read window elapses.
  ///   `verificationId` from [onCodeSent] is still valid for manual entry —
  ///   this is informational, not a hard failure.
  /// - [onFailed] receives an already-localized (Bahasa Indonesia) message;
  ///   see [describeFirebaseAuthError] for the code -> message mapping, which
  ///   [signInWithSmsCode] callers should also use for consistent wording.
  Future<void> verifyPhoneNumber({
    required String phoneNumber,
    required void Function(String verificationId, int? resendToken) onCodeSent,
    required void Function(String message) onFailed,
    void Function(String idToken)? onAutoVerified,
    void Function(String verificationId)? onAutoRetrievalTimeout,
    int? forceResendingToken,
  }) async {
    await _auth.verifyPhoneNumber(
      phoneNumber: phoneNumber,
      timeout: const Duration(seconds: 60),
      forceResendingToken: forceResendingToken,
      verificationCompleted: (PhoneAuthCredential credential) async {
        try {
          final cred = await _auth.signInWithCredential(credential);
          final token = await cred.user?.getIdToken();
          if (token != null) onAutoVerified?.call(token);
        } catch (e) {
          onFailed(describeFirebaseAuthError(e));
        }
      },
      verificationFailed: (FirebaseAuthException e) {
        onFailed(describeFirebaseAuthError(e));
      },
      codeSent: (String verificationId, int? resendToken) {
        onCodeSent(verificationId, resendToken);
      },
      codeAutoRetrievalTimeout: (String verificationId) {
        onAutoRetrievalTimeout?.call(verificationId);
      },
    );
  }

  /// Completes sign-in with the manually entered SMS code and returns the
  /// Firebase ID token to hand to the backend. Throws [FirebaseAuthException]
  /// on a wrong/expired code — callers should render it with
  /// [describeFirebaseAuthError].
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
      throw FirebaseAuthException(
          code: 'no-id-token', message: 'Gagal mendapat token.');
    }
    return token;
  }

  Future<String?> currentIdToken({bool forceRefresh = false}) async {
    return _auth.currentUser?.getIdToken(forceRefresh);
  }

  /// Firebase error codes that mean the Firebase session itself is gone for
  /// good — retrying cannot help, the user must sign in again.
  static const _sessionGoneCodes = {
    'user-token-expired',
    'invalid-user-token',
    'user-disabled',
    'user-not-found',
  };

  /// Firebase ID token for the silent backend-session refresh (K-07).
  ///
  /// Returns null when there is definitively no Firebase session (signed
  /// out, or revoked/disabled) — the caller then logs out. Any other failure
  /// (typically no network) is rethrown so the caller treats it as
  /// transient and does NOT log the patient out.
  Future<String?> idTokenForRefresh() async {
    final user = _auth.currentUser;
    if (user == null) return null;
    try {
      return await user.getIdToken();
    } on FirebaseAuthException catch (e) {
      if (_sessionGoneCodes.contains(e.code)) return null;
      rethrow;
    }
  }

  Future<void> signOut() => _auth.signOut();
}

/// Maps a Firebase Phone Auth failure to a ready-to-display Bahasa Indonesia
/// message. Shared by the "send code" and "verify code" paths so the same
/// underlying failure always reads the same way to the Heart Warrior / Guardian
/// signing in.
String describeFirebaseAuthError(Object error) {
  if (error is FirebaseAuthException) {
    switch (error.code) {
      case 'invalid-phone-number':
        return 'Format nomor telepon tidak valid. Gunakan format 08xx atau +62xx.';
      case 'too-many-requests':
        return 'Terlalu banyak percobaan dari nomor ini. Coba lagi beberapa saat lagi.';
      case 'quota-exceeded':
        return 'Kuota verifikasi SMS terlampaui. Coba lagi nanti.';
      case 'session-expired':
      case 'invalid-verification-id':
        return 'Sesi kode OTP sudah kedaluwarsa. Ketuk "Kirim Ulang Kode".';
      case 'invalid-verification-code':
        return 'Kode OTP salah. Periksa kembali dan coba lagi.';
      case 'network-request-failed':
        return 'Tidak ada koneksi internet. Periksa jaringan Anda.';
      case 'user-disabled':
        return 'Akun ini telah dinonaktifkan.';
      case 'operation-not-allowed':
        return 'Login dengan nomor telepon belum diaktifkan untuk aplikasi ini.';
      default:
        return error.message ?? 'Verifikasi gagal (${error.code}).';
    }
  }
  return error.toString();
}
