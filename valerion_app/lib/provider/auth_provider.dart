import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../model/user.dart';
import '../service/api_service.dart';
import '../service/fall_guard_service.dart';
import '../service/medication_reminder_service.dart';

/// Holds the authenticated session: the backend JWT + the [User] record.
///
/// The token is mirrored into [ApiService.authToken] (static) so every
/// `ApiService()` created across the app is authenticated, and persisted to
/// shared_preferences so a session survives an app restart.
class AuthProvider extends ChangeNotifier {
  static const _kToken = 'valerion.auth.token';
  static const _kUser = 'valerion.auth.user';

  final ApiService _api = ApiService();
  final FallGuardService _nativeBridge = FallGuardService();

  User? _user;
  String? _token;
  bool _bootstrapped = false;

  /// One-shot explanation of why the previous session ended, consumed by
  /// [LoginScreen]. Held here instead of passed through a route argument
  /// because logout is triggered from `ApiService` (static) and the router
  /// only sees `isLoggedIn` flip.
  String? _sessionEndedReason;

  /// Bound once at app startup (see main.dart) to [FallGuardProvider.stop].
  /// Kept as a plain callback rather than a direct FallGuardProvider
  /// reference so this provider doesn't need to know that type exists.
  Future<void> Function()? _stopFallGuard;

  /// Wires the FallGuard shutdown hook so [logout] can stop the native
  /// foreground service (and its location posts) instead of leaving it
  /// running with a token that's about to be cleared.
  void bindFallGuardStop(Future<void> Function() stopper) {
    _stopFallGuard = stopper;
  }

  /// Wires the S-12 cleanup hook so [logout] can clear this session's
  /// pending-SOS queue (EmergencyProvider.clearPendingSos, bound in
  /// main.dart). Plain callback, same reasoning as [_stopFallGuard]: this
  /// provider must not know the EmergencyProvider type exists.
  Future<void> Function()? _emergencyCleanup;

  /// Binds the pending-SOS queue cleanup invoked by [logout].
  void bindEmergencyCleanup(Future<void> Function() cleanup) {
    _emergencyCleanup = cleanup;
  }

  User? get user => _user;
  String? get token => _token;
  bool get isLoggedIn => _token != null && _token!.isNotEmpty;
  bool get hasRole => _user?.hasRole ?? false;
  bool get bootstrapped => _bootstrapped;

  /// Why the last session ended, if it ended unexpectedly. Null after a normal
  /// user-initiated logout or once [clearSessionEndedReason] has been called.
  String? get sessionEndedReason => _sessionEndedReason;

  /// Consumes the reason so it is shown exactly once — a stale banner after the
  /// patient has read it is worse than none.
  void clearSessionEndedReason() {
    if (_sessionEndedReason == null) return;
    _sessionEndedReason = null;
    notifyListeners();
  }

  /// Loads any persisted session on app start.
  Future<void> bootstrap() async {
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString(_kToken);
    final rawUser = prefs.getString(_kUser);
    if (rawUser != null) {
      try {
        _user = User.fromJson(jsonDecode(rawUser) as Map<String, dynamic>);
      } catch (_) {
        _user = null;
      }
    }
    ApiService.authToken = _token;
    if (_token != null && _token!.isNotEmpty) {
      // Native store (credentialPrefs) also survives app restarts, but a
      // fresh install/data-clear plus a restored shared_preferences backup
      // could leave it empty while this does not — keep both in sync on
      // every cold start, not just at login (FR-06 SOS Widget).
      unawaited(_nativeBridge.persistCredentials(
          authToken: _token!, baseUrl: ApiConfig.origin));
    }
    _bootstrapped = true;
    notifyListeners();
  }

  /// POST /auth/register — exchange the Firebase ID token for a backend session.
  Future<void> registerOrLogin({
    String firebaseIdToken = '',
    required String phoneNumber,
    String firebaseUid = '',
  }) async {
    final resp = await _api.post('/auth/register', {
      'firebase_id_token': firebaseIdToken,
      'phone_number': phoneNumber,
      'firebase_uid': firebaseUid,
    });
    await _apply(resp);
  }

  /// POST /auth/role — set the account role; backend re-issues the JWT.
  Future<void> selectRole(String role) async {
    final resp = await _api.post('/auth/role', {'role': role});
    await _apply(resp);
  }

  /// GET /auth/me — refresh the cached user record.
  Future<void> refreshMe() async {
    final resp = await _api.get('/auth/me');
    _user = User.fromJson(resp);
    await _persist();
    notifyListeners();
  }

  /// Silent session refresh (K-07 / decision D6), plugged into
  /// [ApiService.onRefreshToken]. Exchanges a Firebase ID token for a new
  /// backend JWT via POST /auth/refresh and applies it everywhere the old
  /// one lived: memory, shared_preferences, and the native credential store
  /// (so FallGuard's background posts and the native SOS use the new token).
  ///
  /// Follows the [ApiService.onRefreshToken] contract: returns the new JWT,
  /// returns null when there is no session to refresh, and lets every error
  /// propagate so ApiService can tell "rejected" from "transient".
  ///
  /// [firebaseIdToken] is injected rather than read from Firebase here, so
  /// this provider does not depend on the Firebase SDK.
  Future<String?> refreshSession(
      Future<String?> Function() firebaseIdToken) async {
    if (!isLoggedIn) return null;
    final idToken = await firebaseIdToken();
    if (idToken == null || idToken.isEmpty) return null;
    final resp =
        await _api.post('/auth/refresh', {'firebase_id_token': idToken});
    final token = resp['token'] as String?;
    if (token == null || token.isEmpty) return null;
    await _apply(resp);
    return token;
  }

  Future<void> logout({String? reason}) async {
    // Guards against a thundering herd of concurrent 401s (e.g. several
    // in-flight requests on an expired token) each triggering their own
    // logout — without this, _stopFallGuard and the prefs writes below
    // would run once per failed request instead of once.
    if (!isLoggedIn) return;

    // One-shot explanation for LoginScreen: dropping the patient back to the
    // login form with no reason reads as "the app broke", and they stop using
    // it. A session that ends is a safety event, not a cosmetic one (B3).
    _sessionEndedReason = reason;

    // Stop FallGuard (native foreground service + location posts) before the
    // token it was started with goes away, so no post can fire afterwards
    // authenticated with a token this provider is about to discard.
    try {
      await _stopFallGuard?.call();
    } catch (_) {
      // Best-effort: a stop failure must not block clearing the session.
    }
    // Medication reminders belong to this session's patient; the next login
    // on this device must not inherit them.
    unawaited(MedicationReminderService.cancelAll());
    // S-12: the pending-SOS queue carries this patient's coordinates and
    // name. Logging out without clearing it lets the next account on the
    // same device see — and flush — a previous patient's queued emergency.
    try {
      await _emergencyCleanup?.call();
    } catch (_) {
      // Best-effort: a failed clear must not block logout. If the persisted
      // copy survives, the next session's loadPendingSos surfaces it as a
      // visible banner instead of a silent cross-account leak.
    }
    _user = null;
    _token = null;
    ApiService.authToken = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kUser);
    notifyListeners();
  }

  Future<void> _apply(Map<String, dynamic> resp) async {
    // A fresh session starts from a known-good state: a degradation banner
    // left over from the previous session must not follow the patient here.
    ApiService.clearSessionDegraded();
    final token = resp['token'] as String?;
    if (token != null && token.isNotEmpty) {
      _token = token;
      ApiService.authToken = token;
      unawaited(_nativeBridge.persistCredentials(
          authToken: token, baseUrl: ApiConfig.origin));
    }
    if (resp['user'] is Map<String, dynamic>) {
      _user = User.fromJson(resp['user'] as Map<String, dynamic>);
    }
    await _persist();
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    if (_token != null) await prefs.setString(_kToken, _token!);
    if (_user != null) await prefs.setString(_kUser, jsonEncode(_user!.toJson()));
  }
}
