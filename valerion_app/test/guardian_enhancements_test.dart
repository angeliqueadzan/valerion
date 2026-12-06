import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:valerion_app/model/guardian_activity.dart';
import 'package:valerion_app/model/saved_location.dart';
import 'package:valerion_app/screen/guardian/alert_location_sheet.dart';
import 'package:valerion_app/screen/guardian/guardian_medication_screen.dart';
import 'package:valerion_app/service/api_service.dart';

http.Response _json(int status, Map<String, dynamic> body) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

void main() {
  setUp(() {
    ApiService.resetForTest();
    ApiService.authToken = 'test-token';
  });
  tearDown(ApiService.resetForTest);

  test('ActivityItem parses optional SOS coordinates', () {
    final withCoords = ActivityItem.fromJson({
      'type': 'sos',
      'title': 'SOS Darurat',
      'detail': 'Lokasi: -6.97300, 107.63000',
      'latitude': -6.973,
      'longitude': 107.63,
      'timestamp': '2026-12-06T11:00:00Z',
    });
    expect(withCoords.hasLocation, isTrue);
    expect(withCoords.latitude, -6.973);
    expect(withCoords.longitude, 107.63);

    final withoutCoords = ActivityItem.fromJson({
      'type': 'medication',
      'title': 'Bisoprolol diminum',
      'detail': 'Tepat waktu',
      'timestamp': '2026-12-06T11:00:00Z',
    });
    expect(withoutCoords.hasLocation, isFalse);
  });

  testWidgets(
      'GuardianMedicationScreen shows per-slot today adherence status alongside schedules',
      (tester) async {
    final now = DateTime.now();
    final morningSlot = DateTime(now.year, now.month, now.day, 8, 0);
    final nightSlot = DateTime(now.year, now.month, now.day, 20, 0);

    final client = MockClient((r) async {
      if (r.url.path.endsWith('/medications')) {
        return _json(200, {
          'data': [
            {
              'id': 'sched-1',
              'heart_warrior_id': 'hw-1',
              'medication_name': 'Bisoprolol',
              'dose': '5 mg',
              'times': ['08:00', '20:00'],
              'meal_timing': 'after_meal',
              'fall_risk_level': 'none',
            }
          ],
        });
      }
      if (r.url.path.endsWith('/medications/today')) {
        return _json(200, {
          'date': '2026-12-06',
          'slots': [
            {
              'schedule_id': 'sched-1',
              'medication_name': 'Bisoprolol',
              'dose': '5 mg',
              'slot_at': morningSlot.toIso8601String(),
              'status': 'on_time',
            },
            {
              'schedule_id': 'sched-1',
              'medication_name': 'Bisoprolol',
              'dose': '5 mg',
              'slot_at': nightSlot.toIso8601String(),
              'status': 'pending',
            },
          ],
          'summary': {'taken': 1, 'late': 0, 'missed': 0, 'pending': 1, 'total': 2},
        });
      }
      return _json(404, {'error': 'not found'});
    });

    await tester.pumpWidget(
      MaterialApp(
        home: GuardianMedicationScreen(
          heartWarriorId: 'hw-1',
          heartWarriorName: 'Ibu Sari',
          api: ApiService(client),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Hari ini: 1 dari 2 dosis sudah diminum'), findsOneWidget);
    expect(find.text('08:00 • Diminum'), findsOneWidget);
    expect(find.text('20:00 • Belum diminum'), findsOneWidget);
    expect(find.text('Laporan'), findsWidgets);
  });

  testWidgets(
      'showSosLocationDetailSheet resolves address, nearby saved location, and acknowledge button',
      (tester) async {
    var acknowledged = false;
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/guardian/reverse-geocode')) {
        return _json(200, {
          'address': 'Jl. Telekomunikasi No. 1, Bandung',
        });
      }
      return _json(404, {'error': 'not found'});
    });

    final saved = <SavedLocation>[
      SavedLocation(
        id: 'loc-1',
        name: 'Rumah',
        category: 'home',
        latitude: -6.9731,
        longitude: 107.6301,
        createdAt: DateTime(2026, 12, 1),
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showSosLocationDetailSheet(
                ctx,
                title: 'SOS Darurat',
                status: 'active',
                createdAtLabel: formatAlertTimestamp('2026-12-06T11:00:00Z'),
                isRedAlert: true,
                isYellowAlert: false,
                latitude: -6.9730,
                longitude: 107.6300,
                batteryLevel: 64,
                savedLocations: saved,
                onAcknowledge: () async => acknowledged = true,
                api: ApiService(client),
              ),
              child: const Text('Buka Detail'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Buka Detail'));
    await tester.pumpAndSettle();

    expect(find.text('SOS Darurat'), findsOneWidget);
    expect(find.textContaining('Dekat Rumah'), findsOneWidget);
    expect(find.text('Jl. Telekomunikasi No. 1, Bandung'), findsOneWidget);
    expect(find.text('Koordinat: -6.973000, 107.630000'), findsOneWidget);
    expect(find.text('BUKA DI GOOGLE MAPS'), findsOneWidget);

    await tester.ensureVisible(find.text('TANDAI SUDAH DITINDAKLANJUTI'));
    await tester.tap(find.text('TANDAI SUDAH DITINDAKLANJUTI'));
    await tester.pumpAndSettle();

    expect(acknowledged, isTrue);
  });
}
