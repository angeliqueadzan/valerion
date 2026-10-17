import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../model/user.dart';
import '../service/api_service.dart';
import '../service/fall_guard_service.dart';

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

  User? get user => _user;
  String? get token => _token;
  bool get isLoggedIn => _token != null && _token!.isNotEmpty;
  bool get hasRole => _user?.hasRole ?? false;
  bool get bootstrapped => _bootstrapped;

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
      // every cold start, not just at login (FR-17 SOS Widget).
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

  Future<void> logout() async {
    // Stop FallGuard (native foreground service + location posts) before the
    // token it was started with goes away, so no post can fire afterwards
    // authenticated with a token this provider is about to discard.
    try {
      await _stopFallGuard?.call();
    } catch (_) {
      // Best-effort: a stop failure must not block clearing the session.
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
