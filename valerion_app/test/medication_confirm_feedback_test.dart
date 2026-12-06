import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:valerion_app/provider/medication_provider.dart';
import 'package:valerion_app/screen/heart_warrior/medication_screen.dart';
import 'package:valerion_app/service/api_service.dart';

/// S-8: when recordAdherence fails (null record), the HW must SEE that the
/// dose was not recorded — silence reads as success on a button that said
/// "SUDAH DIMINUM". Retry must be invited, never assumed.
http.Response _json(int status, Map<String, dynamic> body) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

/// GET /medications returns one schedule; every POST adherence fails 500.
MockClient failingAdherenceBackend() => MockClient((r) async {
      if (r.method == 'GET' && r.url.path.endsWith('/medications')) {
        return _json(200, {
          'data': [
            {
              'id': 'sched-1',
              'heart_warrior_id': 'hw-1',
              'medication_name': 'Bisoprolol',
              'dose': '5 mg',
              'times': ['03:00'],
              'meal_timing': 'before_meal',
              'fall_risk_level': 'none',
              'created_at': '2026-01-01T00:00:00Z',
            }
          ],
        });
      }
      if (r.method == 'GET' && r.url.path.endsWith('/medications/today')) {
        return _json(200, {
          'slots': [
            {
              'schedule_id': 'sched-1',
              'medication_name': 'Bisoprolol',
              'dose': '5 mg',
              'slot_at': DateTime.now()
                  .subtract(const Duration(minutes: 1))
                  .toIso8601String(),
              'status': 'pending',
            }
          ],
        });
      }
      return _json(500, {'error': 'database unavailable'});
    });

Widget _screen(http.Client client) {
  return ChangeNotifierProvider<MedicationProvider>.value(
    value: MedicationProvider(api: ApiService(client)),
    child: const MaterialApp(home: MedicationScreen()),
  );
}

void main() {
  setUp(() {
    ApiService.resetForTest();
    ApiService.authToken = 'test-token';
  });
  tearDown(ApiService.resetForTest);

  testWidgets('failed dose confirmation shows the coral error SnackBar',
      (tester) async {
    await tester.pumpWidget(_screen(failingAdherenceBackend()));
    await tester.pumpAndSettle();

    // The reminder overlay is pushed for the due, unconfirmed slot. Dismiss
    // it so the medication list underneath is reachable.
    await tester.tap(find.text('LEWATI / NANTI'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('SUDAH DIMINUM'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Dosis TIDAK tercatat'), findsOneWidget);
    expect(find.textContaining('Tercatat: tepat waktu'), findsNothing);
  });
}
