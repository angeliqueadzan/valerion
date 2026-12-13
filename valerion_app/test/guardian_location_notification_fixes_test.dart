import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:valerion_app/config/theme.dart';
import 'package:valerion_app/model/emergency.dart';
import 'package:valerion_app/model/guardian_activity.dart';
import 'package:valerion_app/model/saved_location.dart';
import 'package:valerion_app/provider/emergency_provider.dart';
import 'package:valerion_app/provider/guardian_notification_provider.dart';
import 'package:valerion_app/screen/guardian/activity_screen.dart';
import 'package:valerion_app/screen/guardian/dashboard_screen.dart';
import 'package:valerion_app/screen/guardian/notification_screen.dart';
import 'package:valerion_app/service/address_resolver.dart';
import 'package:valerion_app/service/api_service.dart';

http.Response _json(int status, Map<String, dynamic> body) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

EmergencyAlert _alert({
  required String id,
  required String status,
  required DateTime createdAt,
  String alertType = 'sos_manual',
  String alertLevel = 'red',
}) =>
    EmergencyAlert(
      id: id,
      heartWarriorId: 'hw-1',
      alertType: alertType,
      alertLevel: alertLevel,
      status: status,
      createdAt: createdAt.toIso8601String(),
    );

void main() {
  setUp(() {
    ApiService.resetForTest();
    ApiService.authToken = 'test-token';
  });
  tearDown(ApiService.resetForTest);

  group('Phase E: AddressResolver', () {
    test('deduplicates concurrent in-flight requests and caches 4-decimal cells',
        () async {
      var calls = 0;
      final gate = Completer<void>();
      final client = MockClient((r) async {
        calls++;
        await gate.future;
        return _json(200, {'address': 'Jl. Telekomunikasi No. 1, Bandung'});
      });

      final resolver = AddressResolver(api: ApiService(client));
      final f1 = resolver.resolve(-6.97301, 107.63031);
      final f2 = resolver.resolve(-6.97304, 107.63034); // same 4-decimal cell
      gate.complete();

      final results = await Future.wait([f1, f2]);
      expect(results, [
        'Jl. Telekomunikasi No. 1, Bandung',
        'Jl. Telekomunikasi No. 1, Bandung',
      ]);
      expect(calls, 1);

      // Subsequent call hits cache without HTTP request.
      final cached = await resolver.resolve(-6.97302, 107.63032);
      expect(cached, 'Jl. Telekomunikasi No. 1, Bandung');
      expect(calls, 1);
    });

    test('never caches empty or failed responses permanently', () async {
      var calls = 0;
      final client = MockClient((r) async {
        calls++;
        if (calls == 1) return _json(200, {'address': ''});
        if (calls == 2) return _json(503, {'error': 'unavailable'});
        return _json(200, {'address': 'Jl. Buah Batu, Bandung'});
      });

      final resolver = AddressResolver(api: ApiService(client));
      expect(await resolver.resolve(-6.95, 107.63), isNull);
      expect(await resolver.resolve(-6.95, 107.63), isNull);
      expect(await resolver.resolve(-6.95, 107.63), 'Jl. Buah Batu, Bandung');
      expect(calls, 3);
    });

    test('resolveListLocationLabel prioritizes saved location > address > fallback',
        () {
      final saved = [
        SavedLocation(
          id: 'loc-1',
          name: 'Rumah',
          category: 'home',
          latitude: -6.9730,
          longitude: 107.6303,
          createdAt: DateTime(2026, 12, 1),
        ),
      ];

      expect(
        resolveListLocationLabel(
          latitude: -6.9730,
          longitude: 107.6303,
          savedLocations: saved,
          resolvedAddress: 'Jl. Telekomunikasi',
        ),
        'Dekat Rumah',
      );
      expect(
        resolveListLocationLabel(
          latitude: -6.9100,
          longitude: 107.6100,
          savedLocations: saved,
          resolvedAddress: 'Jl. Braga, Bandung',
        ),
        'Jl. Braga, Bandung',
      );
      expect(
        resolveListLocationLabel(
          latitude: -6.9100,
          longitude: 107.6100,
          savedLocations: saved,
          resolvedAddress: null,
        ),
        'Lokasi tercatat',
      );
      expect(
        resolveListLocationLabel(
          latitude: null,
          longitude: null,
          savedLocations: saved,
        ),
        isNull,
      );
    });
  });

  group('Phase F: ActivityItem metadata & acknowledge guard', () {
    test('parses id, status, battery_level and blocks acknowledge on yellow_alert',
        () {
      final activeFall = ActivityItem.fromJson({
        'id': 'ea-1',
        'type': 'fall_detected',
        'title': 'Jatuh Terdeteksi',
        'detail': 'Lokasi tercatat',
        'status': 'active',
        'battery_level': 72,
        'latitude': -6.973,
        'longitude': 107.63,
        'timestamp': '2026-12-13T02:00:00Z',
      });
      expect(activeFall.id, 'ea-1');
      expect(activeFall.status, 'active');
      expect(activeFall.batteryLevel, 72);
      expect(activeFall.canAcknowledge, isTrue);

      final ackedSos = ActivityItem.fromJson({
        'id': 'ea-2',
        'type': 'sos',
        'title': 'SOS Darurat',
        'detail': 'SOS terkirim',
        'status': 'acknowledged',
        'timestamp': '2026-12-13T02:00:00Z',
      });
      expect(ackedSos.canAcknowledge, isFalse);

      // Yellow alerts come from yellow_alert_logs — never acknowledgeable via
      // emergency_alerts endpoint even if status were somehow set to 'active'.
      final yellow = ActivityItem.fromJson({
        'id': 'yal-1',
        'type': 'yellow_alert',
        'title': 'Yellow Alert',
        'detail': 'Pusing',
        'status': 'active',
        'timestamp': '2026-12-13T02:00:00Z',
      });
      expect(yellow.canAcknowledge, isFalse);
    });
  });

  group('Phase G: filterBerandaTodayAlerts', () {
    test('keeps active alerts from yesterday and caps today preview at 5', () {
      final now = DateTime(2026, 12, 13, 10, 0);
      final yesterday = DateTime(2026, 12, 12, 22, 0);
      final alerts = [
        _alert(id: 'active-old', status: 'active', createdAt: yesterday),
        _alert(id: 'acked-old', status: 'acknowledged', createdAt: yesterday),
        for (var i = 1; i <= 6; i++)
          _alert(
            id: 'today-$i',
            status: 'acknowledged',
            createdAt: DateTime(2026, 12, 13, i, 0),
          ),
      ];

      final visible = filterBerandaTodayAlerts(alerts, now: now, maxItems: 5);
      expect(visible.map((a) => a.id).toList(), [
        'active-old',
        'today-1',
        'today-2',
        'today-3',
        'today-4',
      ]);
    });
  });

  group('Phase C/D/F widget flows', () {
    testWidgets(
        'ActivityScreen allows tapping yellow_alert without GPS and hides chevron on medication',
        (tester) async {
      final client = MockClient((r) async {
        if (r.url.path.endsWith('/guardian/activity-log')) {
          return _json(200, {
            'data': [
              {
                'id': 'yal-1',
                'type': 'yellow_alert',
                'title': 'Yellow Alert',
                'detail': 'Dada berdebar cepat',
                'timestamp': DateTime.now().toIso8601String(),
              },
              {
                'id': 'med-1',
                'type': 'medication',
                'title': 'Bisoprolol diminum',
                'detail': 'Tepat waktu',
                'timestamp': DateTime.now().toIso8601String(),
              },
            ],
          });
        }
        return _json(404, {'error': 'not found'});
      });

      final api = ApiService(client);
      await tester.pumpWidget(
        ChangeNotifierProvider<EmergencyProvider>(
          create: (_) => EmergencyProvider(api: api),
          child: MaterialApp(
            theme: ValerionTheme.theme,
            home: Scaffold(
              body: ActivityScreen(
                heartWarriorId: 'hw-1',
                api: api,
                addressResolver: AddressResolver(api: api),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Exactly one chevron (for yellow_alert; none for medication).
      expect(find.byIcon(Icons.chevron_right), findsOneWidget);

      // Tapping yellow_alert opens detail sheet with symptom and no acknowledge CTA.
      await tester.tap(find.text('Yellow Alert'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Dada berdebar cepat'), findsWidgets);
      expect(find.text('TANDAI SUDAH DITINDAKLANJUTI'), findsNothing);
    });

    testWidgets(
        'NotificationScreen displays distinct patient names for 2 HWs and forwards hwId on Beranda tap',
        (tester) async {
      String? requestedHwId;
      final client = MockClient((r) async {
        if (r.url.path.endsWith('/guardian/notifications')) {
          return _json(200, {
            'data': [
              {
                'id': 'n-1',
                'hw_id': 'hw-2',
                'hw_name': 'Pak Budi',
                'type': 'yellow_alert',
                'title': 'Yellow Alert',
                'detail': 'Pusing ringan',
                'created_at': DateTime.now().toIso8601String(),
              },
            ],
            'derived': [
              {
                'schedule_id': 's-1',
                'heart_warrior_id': 'hw-1',
                'hw_name': 'Ibu Siti',
                'medication_name': 'Amlodipine',
                'slot_at': DateTime.now().toIso8601String(),
              },
            ],
            'unread_count': 1,
          });
        }
        if (r.url.path.endsWith('/read') && r.method == 'PATCH') {
          return _json(200, {'ok': true});
        }
        return _json(404, {'error': 'not found'});
      });

      final provider = GuardianNotificationProvider(api: ApiService(client));
      await tester.pumpWidget(
        ChangeNotifierProvider<GuardianNotificationProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: ValerionTheme.theme,
            home: Scaffold(
              body: NotificationScreen(
                onOpenBeranda: (hwId) => requestedHwId = hwId,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pak Budi'), findsOneWidget);
      expect(find.text('Ibu Siti'), findsOneWidget);

      await tester.tap(find.text('Yellow Alert'));
      await tester.pumpAndSettle();

      expect(find.text('Pasien: Pak Budi'), findsOneWidget);
      await tester.tap(find.text('LIHAT DI BERANDA'));
      await tester.pumpAndSettle();

      expect(requestedHwId, 'hw-2');
    });
  });
}
