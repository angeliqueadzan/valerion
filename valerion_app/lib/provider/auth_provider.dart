import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../model/user.dart';
import '../service/api_service.dart';

/// Holds the authenticated session: the backend JWT + the [User] record.
///
/// The token is mirrored into [ApiService.authToken] (static) so every
/// `ApiService()` created across the app is authenticated, and persisted to
/// shared_preferences so a session survives an app restart.
class AuthProvider extends ChangeNotifier {
  static const _kToken = 'valerion.auth.token';
  static const _kUser = 'valerion.auth.user';

  final ApiService _api = ApiService();

  User? _user;
  String? _token;
  bool _bootstrapped = false;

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
