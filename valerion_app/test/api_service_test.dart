import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valerion_app/service/api_service.dart';

/// K-07: a 401 must first try a silent session refresh and re-send the
/// request once. Logout happens only when the refresh is definitively
/// rejected — never on a transient failure, because logout stops FallGuard.

http.Response _json(int status, Map<String, dynamic> body) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

String? _bearer(http.Request r) => r.headers['Authorization'];

void main() {
  late int unauthorizedCalls;
  late int refreshCalls;

  setUp(() {
    ApiService.resetForTest();
    unauthorizedCalls = 0;
    refreshCalls = 0;
    ApiService.authToken = 'old';
    ApiService.onUnauthorized = () => unauthorizedCalls++;
  });

  tearDown(ApiService.resetForTest);

  /// Backend stand-in: any request bearing `old` gets 401, `new` gets 200.
  MockClient backend({void Function(http.Request)? onRequest}) =>
      MockClient((r) async {
        onRequest?.call(r);
        if (_bearer(r) == 'Bearer new') return _json(200, {'ok': true});
        return _json(401, {'error': 'invalid or expired token'});
      });

  test('401 -> refresh -> request re-sent once with the new token -> 200',
      () async {
    final seen = <String?>[];
    ApiService.onRefreshToken = () async {
      refreshCalls++;
      return 'new';
    };
    final api = ApiService(backend(onRequest: (r) => seen.add(_bearer(r))));

    final resp = await api.get('/medications');

    expect(resp['ok'], true);
    expect(seen, ['Bearer old', 'Bearer new']);
    expect(refreshCalls, 1);
    expect(unauthorizedCalls, 0, reason: 'a repaired 401 must not log out');
    expect(ApiService.authToken, 'new');
  });

  test('POST body survives the retry', () async {
    final bodies = <String>[];
    ApiService.onRefreshToken = () async => 'new';
    final api = ApiService(backend(onRequest: (r) => bodies.add(r.body)));

    await api.post('/emergency/sos', {'source': 'sos_manual'});

    expect(bodies, hasLength(2));
    expect(bodies[0], bodies[1]);
    expect(jsonDecode(bodies[1]), {'source': 'sos_manual'});
  });

  test('refresh definitively rejected (null) -> logout exactly once', () async {
    ApiService.onRefreshToken = () async {
      refreshCalls++;
      return null;
    };
    final api = ApiService(backend());

    await expectLater(api.get('/medications'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)));
    expect(refreshCalls, 1);
    expect(unauthorizedCalls, 1);
  });

  for (final status in [401, 404, 501]) {
    test('refresh endpoint answers $status -> logout exactly once', () async {
      ApiService.onRefreshToken = () async {
        refreshCalls++;
        throw ApiException(status, 'rejected');
      };
      final api = ApiService(backend());

      await expectLater(api.get('/medications'), throwsA(isA<ApiException>()));
      expect(refreshCalls, 1);
      expect(unauthorizedCalls, 1);
    });
  }

  final transientFailures = <String, Object>{
    'no network': ApiException(0, 'Tidak dapat terhubung ke server.'),
    'timeout': TimeoutException('slow'),
    'rate limited (429)': ApiException(429, 'too many'),
    'backend 500': ApiException(500, 'boom'),
    'backend 503': ApiException(503, 'down'),
  };
  transientFailures.forEach((name, error) {
    test('refresh fails transiently ($name) -> NO logout, 401 surfaces',
        () async {
      ApiService.onRefreshToken = () async {
        refreshCalls++;
        throw error;
      };
      final api = ApiService(backend());

      await expectLater(
          api.get('/medications'),
          throwsA(
              isA<ApiException>().having((e) => e.statusCode, 'status', 401)));
      expect(unauthorizedCalls, 0,
          reason: 'a network blip must not log the patient out');
      expect(ApiService.authToken, 'old');

      // The next request tries the refresh again — nothing is latched.
      await expectLater(api.get('/medications'), throwsA(isA<ApiException>()));
      expect(refreshCalls, 2);
    });
  });

  test('still 401 after a successful refresh -> one retry only, then logout',
      () async {
    var requests = 0;
    ApiService.onRefreshToken = () async {
      refreshCalls++;
      return 'new';
    };
    final api = ApiService(MockClient((r) async {
      requests++;
      return _json(401, {'error': 'nope'}); // rejects even the new token
    }));

    await expectLater(api.get('/medications'), throwsA(isA<ApiException>()));
    expect(requests, 2, reason: 'original + exactly one retry, no loop');
    expect(refreshCalls, 1);
    expect(unauthorizedCalls, 1);
  });

  test('concurrent 401s share ONE refresh (single-flight)', () async {
    final gate = Completer<String?>();
    ApiService.onRefreshToken = () {
      refreshCalls++;
      return gate.future;
    };
    final api = ApiService(backend());

    final all = Future.wait([
      api.get('/medications'),
      api.get('/emergency/alerts'),
      api.get('/pairing/status'),
    ]);
    await Future<void>.delayed(Duration.zero); // let all three hit 401
    await Future<void>.delayed(Duration.zero);
    gate.complete('new');

    final results = await all;
    expect(results.every((r) => r['ok'] == true), true);
    expect(refreshCalls, 1);
    expect(unauthorizedCalls, 0);
  });

  test('concurrent 401s with a rejected refresh -> ONE logout', () async {
    final gate = Completer<String?>();
    ApiService.onRefreshToken = () {
      refreshCalls++;
      return gate.future;
    };
    final api = ApiService(backend());

    final futures = [
      api.get('/medications'),
      api.get('/emergency/alerts'),
    ].map((f) => f.then<Object?>((v) => v, onError: (Object e) => e)).toList();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    gate.complete(null);

    final results = await Future.wait(futures);
    expect(results.every((r) => r is ApiException), true);
    expect(refreshCalls, 1);
    expect(unauthorizedCalls, 1);
  });

  test('401 on /auth/refresh itself never recurses or logs out by itself',
      () async {
    ApiService.onRefreshToken = () async {
      refreshCalls++;
      return 'new';
    };
    final api = ApiService(backend());

    await expectLater(
        api.post('/auth/refresh', {'firebase_id_token': 'x'}),
        throwsA(
            isA<ApiException>().having((e) => e.statusCode, 'status', 401)));
    expect(refreshCalls, 0, reason: 'refresh must not trigger a refresh');
    expect(unauthorizedCalls, 0,
        reason: 'the refresh flow, not the refresh request, decides logout');
  });

  test('401 on /auth/register (login) does not attempt a refresh', () async {
    ApiService.onRefreshToken = () async {
      refreshCalls++;
      return 'new';
    };
    final api = ApiService(backend());

    await expectLater(api.post('/auth/register', {'phone_number': 'x'}),
        throwsA(isA<ApiException>()));
    expect(refreshCalls, 0);
    expect(unauthorizedCalls, 1);
  });

  test('401 with no session at all -> no refresh attempt', () async {
    ApiService.authToken = null;
    ApiService.onRefreshToken = () async {
      refreshCalls++;
      return 'new';
    };
    final api = ApiService(MockClient((r) async => _json(401, {})));

    await expectLater(api.get('/medications'), throwsA(isA<ApiException>()));
    expect(refreshCalls, 0);
    expect(unauthorizedCalls, 1);
  });

  test('no refresh callback wired -> old behaviour: logout', () async {
    final api = ApiService(backend());

    await expectLater(api.get('/medications'), throwsA(isA<ApiException>()));
    expect(unauthorizedCalls, 1);
  });

  test('non-401 errors are untouched by the refresh logic', () async {
    ApiService.onRefreshToken = () async {
      refreshCalls++;
      return 'new';
    };
    final api =
        ApiService(MockClient((r) async => _json(403, {'error': 'forbidden'})));

    await expectLater(
        api.get('/medications'),
        throwsA(isA<ApiException>()
            .having((e) => e.statusCode, 'status', 403)
            .having((e) => e.message, 'message', 'forbidden')));
    expect(refreshCalls, 0);
    expect(unauthorizedCalls, 0);
  });

  group('proactive refresh (K-07 follow-up)', () {
    String jwtExpiringIn(Duration d) {
      final exp = DateTime.now().add(d).millisecondsSinceEpoch ~/ 1000;
      final header = base64Url.encode(utf8.encode('{"alg":"none"}'));
      final payload = base64Url.encode(utf8.encode('{"exp":$exp}'));
      return '$header.$payload.signature';
    }

    MockClient accepting() => MockClient((r) async => _json(200, {'ok': true}));

    test('a token close to expiry is refreshed without waiting for a 401',
        () async {
      ApiService.authToken = jwtExpiringIn(const Duration(minutes: 10));
      ApiService.onRefreshToken = () async {
        refreshCalls++;
        return 'new';
      };

      final resp = await ApiService(accepting()).get('/medications');
      await Future<void>.delayed(Duration.zero);

      expect(resp['ok'], true);
      expect(refreshCalls, 1);
      expect(ApiService.authToken, 'new');
      expect(unauthorizedCalls, 0);
    });

    test('a token with more than 60 minutes left is left alone', () async {
      ApiService.authToken = jwtExpiringIn(const Duration(hours: 2));
      ApiService.onRefreshToken = () async {
        refreshCalls++;
        return 'new';
      };

      await ApiService(accepting()).get('/medications');
      await Future<void>.delayed(Duration.zero);

      expect(refreshCalls, 0);
    });

    test('an opaque token is not parsed and not refreshed', () async {
      ApiService.onRefreshToken = () async {
        refreshCalls++;
        return 'new';
      };

      await ApiService(accepting()).get('/medications');
      await Future<void>.delayed(Duration.zero);

      expect(refreshCalls, 0);
      expect(jwtExpiry('old'), isNull);
    });

    test('login and refresh endpoints never start a proactive refresh',
        () async {
      ApiService.authToken = jwtExpiringIn(const Duration(minutes: 5));
      ApiService.onRefreshToken = () async {
        refreshCalls++;
        return 'new';
      };

      await ApiService(accepting()).post('/auth/register', {'phone_number': 'x'});
      await ApiService(accepting()).post('/auth/refresh', {'firebase_id_token': 'x'});
      await Future<void>.delayed(Duration.zero);

      expect(refreshCalls, 0);
    });

    test('a transient proactive failure is not retried on every request',
        () async {
      ApiService.authToken = jwtExpiringIn(const Duration(minutes: 5));
      ApiService.onRefreshToken = () async {
        refreshCalls++;
        throw ApiException(503, 'down');
      };

      final api = ApiService(accepting());
      await api.get('/medications');
      await api.get('/medications');
      await Future<void>.delayed(Duration.zero);

      expect(refreshCalls, 1);
      expect(unauthorizedCalls, 0,
          reason: 'a transient failure must not log the patient out');
    });
  });

  // The banner in main.dart reads this notifier; three consecutive transient
  // failures mean the only token the app has may already be unusable for the
  // native SOS, so the UI must say so instead of looking healthy (K-07 B1).
  group('degraded session indicator', () {
    MockClient expiring() => MockClient((r) async =>
        r.headers['Authorization'] == 'Bearer old'
            ? _json(401, {'error': 'expired'})
            : _json(200, {'ok': true}));

    Future<void> failThreeTimes(MockClient client) async {
      for (var i = 0; i < 3; i++) {
        await expectLater(
            ApiService(client).get('/medications'), throwsA(isA<ApiException>()));
      }
    }

    test('two transient failures are not enough to raise the banner', () async {
      ApiService.onRefreshToken = () async {
        refreshCalls++;
        throw ApiException(503, 'down');
      };

      for (var i = 0; i < 2; i++) {
        await expectLater(
            ApiService(expiring()).get('/medications'),
            throwsA(isA<ApiException>()));
      }

      expect(ApiService.sessionDegraded.value, false);
      expect(unauthorizedCalls, 0);
    });

    test('three transient failures raise it and a success clears it', () async {
      var failing = true;
      ApiService.onRefreshToken = () async {
        refreshCalls++;
        if (failing) throw ApiException(503, 'down');
        return 'new';
      };

      final api = ApiService(expiring());
      await failThreeTimes(expiring());
      expect(refreshCalls, 3);
      expect(ApiService.sessionDegraded.value, true);
      expect(unauthorizedCalls, 0,
          reason: 'transient failures must never log the patient out');

      failing = false;
      await api.get('/medications');
      expect(ApiService.sessionDegraded.value, false);
      expect(ApiService.authToken, 'new');
    });
  });
}
