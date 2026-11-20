import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valerion_app/provider/emergency_provider.dart';
import 'package:valerion_app/service/api_service.dart';

/// 5e/S-4: the client generates ONE client_event_id per logical alert and
/// reuses it across the in-provider retry, the offline-queue payload, and the
/// late flush — the backend's (heart_warrior_id, client_event_id) dedupe
/// absorbs the retry instead of double-alerting the Guardian.
http.Response _json(int status, [Map<String, dynamic> body = const {'ok': true}]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

void main() {
  // POST bodies observed by the mock backend, per endpoint.
  final sosIds = <String>[];
  final yellowIds = <String>[];
  // Number of initial /emergency/sos calls that fail (simulating the offline
  // window before the flush succeeds).
  var failFirstSosCalls = 0;

  late EmergencyProvider provider;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.resetForTest();
    ApiService.authToken = 'test-token';
    sosIds.clear();
    yellowIds.clear();
    failFirstSosCalls = 2;

    final client = MockClient((r) async {
      if (r.method == 'POST' && r.url.path.endsWith('/emergency/sos')) {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        sosIds.add((body['client_event_id'] ?? '') as String);
        if (sosIds.length <= failFirstSosCalls) {
          return _json(500, {'error': 'network down'});
        }
        return _json(201, {'id': 'alert-1'});
      }
      if (r.method == 'POST' && r.url.path.endsWith('/emergency/yellow-alert')) {
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        yellowIds.add((body['client_event_id'] ?? '') as String);
        return _json(201, {'id': 'alert-y'});
      }
      return _json(200, {'ok': true});
    });

    provider = EmergencyProvider(api: ApiService(client));
  });

  tearDown(ApiService.resetForTest);

  test('retry reuses the same id and the queued payload carries it',
      () async {
    final delivered =
        await provider.triggerSOS(null, null, source: 'sos_manual');
    expect(delivered, isFalse, reason: 'both attempts fail (offline window)');

    expect(sosIds.length, 2, reason: 'two in-provider attempts');
    expect(sosIds.first, isNotEmpty);
    expect(sosIds[0], sosIds[1],
        reason: 'the retry is the SAME logical alert — same id');
    expect(provider.hasPendingSos, isTrue);
    expect(provider.pendingSos.single['client_event_id'], sosIds.first,
        reason: 'the queue must carry the id for the later flush');
  });

  test('flush forwards the ORIGINAL id (a late flush cannot duplicate)',
      () async {
    await provider.triggerSOS(null, null, source: 'sos_manual');
    expect(sosIds.length, 2); // both attempts failed

    final flushed = await provider.flushPendingSos();
    expect(flushed, isTrue, reason: 'the third call succeeds (network back)');
    expect(sosIds.length, 3);
    expect(sosIds[2], sosIds.first,
        reason: 'flush must forward the queued id, not mint a new one');
    expect(provider.hasPendingSos, isFalse);
  });

  test('a new logical alert gets a NEW id', () async {
    failFirstSosCalls = 0;
    await provider.triggerSOS(null, null, source: 'sos_manual');
    final first = sosIds.single;

    failFirstSosCalls = 0;
    await provider.triggerSOS(null, null, source: 'sos_manual');
    expect(sosIds.length, 2);
    expect(sosIds[1], isNot(first),
        reason: 'a distinct SOS press is a distinct logical alert');
  });

  test('yellow alert carries a client_event_id', () async {
    final delivered =
        await provider.triggerYellowAlert(null, null, symptoms: 'pusing');
    expect(delivered, isTrue);
    expect(yellowIds.single, isNotEmpty);
  });
}
