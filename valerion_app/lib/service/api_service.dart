import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../config/api_config.dart';

/// Thrown for any non-2xx response. [message] carries the backend's `error`
/// string when present — the recovered screens read `e.message` directly.
class ApiException implements Exception {
  final int statusCode;
  final String message;
  ApiException(this.statusCode, this.message);

  @override
  String toString() => 'ApiException($statusCode): $message';
}

/// Thin JSON HTTP client for the Valerion backend.
///
/// The recovered code creates `ApiService()` freely all over the app, so the
/// session token is held statically and shared across every instance. It is
/// set by AuthProvider after login and cleared on logout.
class ApiService {
  // No timeout on dart:http is indefinite — over a flaky link (e.g. `adb
  // reverse` dropping a stale keep-alive connection) a call can hang forever
  // instead of failing, which on the DARURAT path means the HW never learns
  // SOS failed. Every call gets an explicit ceiling instead.
  static const Duration _timeout = Duration(seconds: 15);

  static String? _authToken;

  static set authToken(String? token) => _authToken = token;
  static String? get authToken => _authToken;

  final http.Client _client;
  ApiService([http.Client? client]) : _client = client ?? http.Client();

  Uri _uri(String path) => Uri.parse('${ApiConfig.baseUrl}$path');

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (_authToken != null && _authToken!.isNotEmpty)
          'Authorization': 'Bearer $_authToken',
      };

  Future<Map<String, dynamic>> get(String path) => _send('GET', path);
  Future<Map<String, dynamic>> post(String path,
          [Map<String, dynamic>? body]) =>
      _send('POST', path, body);
  Future<Map<String, dynamic>> put(String path, [Map<String, dynamic>? body]) =>
      _send('PUT', path, body);
  Future<Map<String, dynamic>> patch(String path,
          [Map<String, dynamic>? body]) =>
      _send('PATCH', path, body);
  Future<Map<String, dynamic>> delete(String path) => _send('DELETE', path);

  Future<Map<String, dynamic>> _send(String method, String path,
      [Map<String, dynamic>? body]) async {
    final uri = _uri(path);
    final payload = body == null ? null : jsonEncode(body);

    http.Response resp;
    try {
      final call = switch (method) {
        'GET' => _client.get(uri, headers: _headers),
        'POST' => _client.post(uri, headers: _headers, body: payload),
        'PUT' => _client.put(uri, headers: _headers, body: payload),
        'PATCH' => _client.patch(uri, headers: _headers, body: payload),
        'DELETE' => _client.delete(uri, headers: _headers),
        _ => throw ApiException(0, 'unsupported method $method'),
      };
      resp = await call.timeout(_timeout);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException(0, 'Waktu permintaan habis. Periksa koneksi Anda.');
    } catch (_) {
      throw ApiException(0, 'Tidak dapat terhubung ke server.');
    }

    dynamic decoded;
    try {
      decoded = resp.body.isEmpty ? <String, dynamic>{} : jsonDecode(resp.body);
    } catch (_) {
      decoded = <String, dynamic>{};
    }

    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is List) return {'data': decoded};
      return {'value': decoded};
    }

    final msg = (decoded is Map && decoded['error'] is String)
        ? decoded['error'] as String
        : 'Terjadi kesalahan (${resp.statusCode}).';
    throw ApiException(resp.statusCode, msg);
  }
}
