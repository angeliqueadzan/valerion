import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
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

  /// Fired when the session is definitively over: a 401 that a silent
  /// refresh could not repair (see [onRefreshToken]), or a 401 on a request
  /// that is not eligible for refresh. Wired in main.dart to
  /// [AuthProvider.logout], which drops the user back to LoginScreen via
  /// _AppRoot's auth.isLoggedIn gate instead of trapping them on a dead-end
  /// screen (e.g. PairingCodeScreen has no nav/logout — "COBA LAGI" would
  /// otherwise just retry the same 401 forever).
  ///
  /// A 401 no longer means logout by itself (K-07 / decision D6): the
  /// backend JWT lives 8 h, and logging an elderly patient out every 8 h
  /// would also stop FallGuard.
  static void Function()? onUnauthorized;

  /// Silent session refresh, wired in main.dart: exchanges the device's
  /// Firebase ID token for a new backend JWT. Contract:
  ///   - returns the new JWT  -> the failed request is retried once with it
  ///   - returns null          -> definitively rejected -> [onUnauthorized]
  ///   - throws ApiException 401/404/501 -> definitively rejected, same
  ///   - throws anything else (timeout, no network, 429, 5xx) -> TRANSIENT:
  ///     no logout, the original 401 surfaces to the caller, and the next
  ///     request tries the refresh again. A network blip must never log the
  ///     patient out and stop FallGuard.
  static Future<String?> Function()? onRefreshToken;

  /// Single-flight guard: several requests hitting 401 at once share one
  /// refresh instead of each starting their own (same reasoning as the
  /// thundering-herd guard in AuthProvider.logout).
  static Future<_RefreshOutcome>? _refreshing;

  /// Endpoints that must never trigger a refresh: the login call has no
  /// session to repair, and the refresh call must not recurse into itself.
  static bool _refreshEligible(String path) =>
      !path.startsWith('/auth/register') && !path.startsWith('/auth/refresh');

  /// Refresh ahead of expiry instead of waiting for a 401 (K-07 follow-up).
  /// Refresh only runs while the Dart process is alive, so the earlier it
  /// happens, the smaller the window in which a killed app leaves the native
  /// SOS with a dead JWT (D14; device-token option C is not built).
  static const Duration _proactiveRefreshWindow = Duration(minutes: 60);

  /// After a transient failure, do not retry the proactive refresh on every
  /// single request — the 401 path will still repair the session if needed.
  static const Duration _proactiveRetryCooldown = Duration(minutes: 5);

  static DateTime? _proactiveAttemptAfter;

  /// Set after [_degradedAfterTransientFailures] consecutive transient refresh
  /// failures and cleared by the next success. The UI turns this into a
  /// non-dismissable banner: without it the app looks healthy while the only
  /// token it has may already be dead — and FallGuard's native SOS uses that
  /// token (K-07, B1).
  static final ValueNotifier<bool> sessionDegraded = ValueNotifier<bool>(false);

  static const int _degradedAfterTransientFailures = 3;
  static int _transientRefreshFailures = 0;

  static void _recordRefreshOutcome(_RefreshOutcome outcome) {
    if (outcome == _RefreshOutcome.refreshed) {
      clearSessionDegraded();
      return;
    }
    if (outcome != _RefreshOutcome.transient) return;
    _transientRefreshFailures++;
    if (_transientRefreshFailures >= _degradedAfterTransientFailures) {
      sessionDegraded.value = true;
    }
  }

  /// Clears the degradation indicator at the start of a fresh session.
  static void clearSessionDegraded() {
    _transientRefreshFailures = 0;
    sessionDegraded.value = false;
  }

  /// Starts a refresh in the background when the session JWT is close to
  /// expiry. Deliberately does not await: the current token is still valid, so
  /// the request in flight proceeds with it.
  static void _maybeRefreshProactively() {
    if (_refreshing != null) return;
    final token = _authToken;
    if (token == null || token.isEmpty) return;
    final expiry = jwtExpiry(token);
    if (expiry == null) return; // opaque token: nothing to schedule
    if (expiry.difference(DateTime.now()) > _proactiveRefreshWindow) return;

    final now = DateTime.now();
    final after = _proactiveAttemptAfter;
    if (after != null && now.isBefore(after)) return;
    _proactiveAttemptAfter = now.add(_proactiveRetryCooldown);
    unawaited(_refreshSession());
  }

  static Future<_RefreshOutcome> _refreshSession() {
    return _refreshing ??=
        _runRefresh().whenComplete(() => _refreshing = null);
  }

  /// Runs at most one refresh. This — not the callers waiting on it — is the
  /// only place that fires [onUnauthorized] for a rejected refresh, so N
  /// concurrent 401s still produce exactly one logout.
  static Future<_RefreshOutcome> _runRefresh() async {
    final refresh = onRefreshToken;
    if (refresh == null) {
      onUnauthorized?.call();
      return _RefreshOutcome.rejected;
    }
    try {
      final token = await refresh();
      if (token == null || token.isEmpty) {
        onUnauthorized?.call();
        return _RefreshOutcome.rejected;
      }
      _authToken = token;
      _recordRefreshOutcome(_RefreshOutcome.refreshed);
      return _RefreshOutcome.refreshed;
    } on ApiException catch (e) {
      if (e.statusCode == 401 || e.statusCode == 404 || e.statusCode == 501) {
        onUnauthorized?.call();
        return _RefreshOutcome.rejected;
      }
      _recordRefreshOutcome(_RefreshOutcome.transient);
      return _RefreshOutcome.transient;
    } catch (_) {
      _recordRefreshOutcome(_RefreshOutcome.transient);
      return _RefreshOutcome.transient;
    }
  }

  /// Test hook: clears every static so one test cannot leak into the next.
  @visibleForTesting
  static void resetForTest() {
    _authToken = null;
    onUnauthorized = null;
    onRefreshToken = null;
    _refreshing = null;
    _proactiveAttemptAfter = null;
    _transientRefreshFailures = 0;
    sessionDegraded.value = false;
  }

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

  /// [isRetry] is true only for the single re-send after a successful
  /// refresh; it is what bounds the 401 handling to one retry per request.
  Future<Map<String, dynamic>> _send(String method, String path,
      [Map<String, dynamic>? body, bool isRetry = false]) async {
    // Pre-flight, never awaited: a session close to expiry is renewed while the
    // app is alive rather than after a 401. Excluded for login/refresh, so it
    // cannot recurse.
    if (_refreshEligible(path)) _maybeRefreshProactively();

    final uri = _uri(path);
    final payload = body == null ? null : jsonEncode(body);
    // The token this attempt is sent with — compared on 401 to detect that
    // another request already refreshed the session in the meantime.
    final sentWith = _authToken;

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
    if (resp.statusCode == 401) {
      final hadSession = sentWith != null && sentWith.isNotEmpty;
      if (!isRetry && hadSession && _refreshEligible(path)) {
        // Someone else already replaced the token while this request was in
        // flight: just re-send with the current one, no second refresh.
        final alreadyRefreshed =
            _authToken != null && _authToken!.isNotEmpty && _authToken != sentWith;
        final outcome = alreadyRefreshed
            ? _RefreshOutcome.refreshed
            : await _refreshSession();
        if (outcome == _RefreshOutcome.refreshed) {
          return _send(method, path, body, true);
        }
        // rejected: _runRefresh already fired onUnauthorized exactly once.
        // transient: stay logged in; surface this 401 to the caller.
      } else if (path.startsWith('/auth/refresh')) {
        // The refresh call itself was refused. _runRefresh decides what
        // that means; firing onUnauthorized here too would log out twice.
      } else {
        // Retry already used, no session, or the login call: final.
        onUnauthorized?.call();
      }
    }
    throw ApiException(resp.statusCode, msg);
  }
}

enum _RefreshOutcome { refreshed, rejected, transient }

/// Expiry (`exp`) of a JWT, or null when [token] is not a readable JWT.
///
/// Never throws: session bookkeeping must not break because a token happens to
/// be opaque or truncated. The signature is not verified here — this only
/// decides *when* to renew, never whether a token is trusted.
DateTime? jwtExpiry(String token) {
  final parts = token.split('.');
  if (parts.length != 3) return null;
  try {
    final payload =
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1])));
    final decoded = jsonDecode(payload);
    if (decoded is! Map) return null;
    final exp = decoded['exp'];
    if (exp is! num) return null;
    return DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true);
  } catch (_) {
    return null;
  }
}
