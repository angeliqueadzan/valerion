import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valerion_app/model/medication.dart';
import 'package:valerion_app/provider/medication_provider.dart';
import 'package:valerion_app/screen/heart_warrior/dose_reminder.dart';
import 'package:valerion_app/screen/heart_warrior/medication_reminder_overlay.dart';
import 'package:valerion_app/service/api_service.dart';
import 'package:valerion_app/service/fall_guard_service.dart';
import 'package:valerion_app/service/medication_reminder_service.dart';

http.Response _json(int status, Map<String, dynamic> body) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

const _scheduleJson = {
  'id': 'sched-1',
  'heart_warrior_id': 'hw-1',
  'medication_name': 'Bisoprolol',
  'dose': '5 mg',
  'times': ['08:00'],
  'meal_timing': 'before_meal',
  'fall_risk_level': 'none',
  'created_at': '2026-01-01T00:00:00Z',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ApiService.resetForTest();
    ApiService.authToken = 'test-token';
    DoseReminderWatcherState.resetForTest();
    await MedicationReminderService.cancelAll();
  });

  tearDown(() async {
    DoseReminderWatcherState.resetForTest();
    ApiService.resetForTest();
  });

  test('slotKey matches epoch-second bucket across local and UTC DateTime', () {
    final local = DateTime(2026, 12, 6, 18, 10);
    final utc = local.toUtc();
    final sec = utc.millisecondsSinceEpoch ~/ 1000;

    expect(
      MedicationReminderService.slotKey('sched-1', local),
      MedicationReminderService.slotKey('sched-1', utc),
    );
    expect(
      MedicationReminderService.slotKey('sched-1', local),
      MedicationReminderService.slotKeyFromEpochSec('sched-1', sec),
    );
  });

  testWidgets(
      'DoseReminderWatcher shows overlay immediately on native medReminderFired even offline',
      (tester) async {
    final now = DateTime.now();
    final slotAt = DateTime(now.year, now.month, now.day, now.hour, now.minute);
    const schedule = MedicationSchedule(
      id: 'sched-1',
      heartWarriorId: 'hw-1',
      medicationName: 'Bisoprolol',
      dose: '5 mg',
      times: ['08:00'],
      mealTiming: 'before_meal',
    );
    await MedicationReminderService.persistSchedules([schedule]);

    // Backend is offline (500 on /today and /medications) — native alarm fire
    // must still pop the in-app overlay on Beranda from cached schedules.
    final client = MockClient((r) async => _json(500, {'error': 'offline'}));
    FallGuardService.setNativeAlertHandlers(
      onCancel: () async => true,
      onSendNow: () async {},
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<MedicationProvider>.value(
        value: MedicationProvider(api: ApiService(client)),
        child: const MaterialApp(
          home: DoseReminderWatcher(
            child: Scaffold(body: Center(child: Text('Beranda'))),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.byType(MedicationReminderOverlay), findsNothing);

    // Simulate native MedReminderReceiver -> MethodChannel "medReminderFired".
    final codec = const StandardMethodCodec();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'valerion/fall_guard',
      codec.encodeMethodCall(MethodCall('medReminderFired', {
        'scheduleId': 'sched-1',
        'slotEpochSec': slotAt.toUtc().millisecondsSinceEpoch ~/ 1000,
        'time': '08:00',
      })),
      (_) {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();

    expect(find.byType(MedicationReminderOverlay), findsOneWidget);
    expect(find.text('Bisoprolol'), findsOneWidget);

    // Tapping LEWATI / NANTI dismisses and records handled so a second watcher
    // never pops the same slot again.
    await tester.tap(find.text('LEWATI / NANTI'));
    await tester.pumpAndSettle();
    expect(find.byType(MedicationReminderOverlay), findsNothing);
    expect(
      await MedicationReminderService.handledKeys(),
      contains(MedicationReminderService.slotKey('sched-1', slotAt)),
    );
  });

  testWidgets('LEWATI / NANTI snoozes the dose, which pops up again later',
      (tester) async {
    final slotAt = DateTime.now().subtract(const Duration(minutes: 1));
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/medications')) {
        return _json(200, {
          'data': [_scheduleJson]
        });
      }
      return _json(200, {'slots': []});
    });
    FallGuardService.setNativeAlertHandlers(
      onCancel: () async => true,
      onSendNow: () async {},
    );
    MedicationReminderService.debugHasNativeAlarms = true;
    addTearDown(() => MedicationReminderService.debugHasNativeAlarms = null);
    final snoozed = <String>[];
    const channel = MethodChannel('valerion/fall_guard');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      if (call.method == 'snoozeMedReminder') {
        snoozed.add(MedicationReminderService.slotKey('sched-1', slotAt));
        return true;
      }
      if (call.method == 'getSnoozedMedReminders') return snoozed;
      if (call.method == 'getHandledMedReminders') return <String>[];
      return true;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    Future<void> fire() async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'valerion/fall_guard',
        const StandardMethodCodec()
            .encodeMethodCall(MethodCall('medReminderFired', {
          'scheduleId': 'sched-1',
          'slotEpochSec': slotAt.toUtc().millisecondsSinceEpoch ~/ 1000,
          'time': '08:00',
        })),
        (_) {},
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      ChangeNotifierProvider<MedicationProvider>.value(
        value: MedicationProvider(api: ApiService(client)),
        child: const MaterialApp(
          home: DoseReminderWatcher(
            child: Scaffold(body: Center(child: Text('Beranda'))),
          ),
        ),
      ),
    );
    await fire();
    await tester.tap(find.text('LEWATI / NANTI'));
    await tester.pumpAndSettle();
    expect(find.byType(MedicationReminderOverlay), findsNothing);
    expect(find.text('Diingatkan lagi 10 menit lagi.'), findsOneWidget);

    // Still inside the 10 minutes: nothing pops up.
    await fire();
    expect(find.byType(MedicationReminderOverlay), findsNothing);

    // The snooze is over and the native alarm fires again.
    snoozed.clear();
    await fire();
    expect(find.byType(MedicationReminderOverlay), findsOneWidget);
  });

  testWidgets(
      'DoseReminderWatcher suppresses slot already handled natively and closes open overlay on native handle',
      (tester) async {
    final slotAt = DateTime.now().subtract(const Duration(minutes: 1));
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/medications')) {
        return _json(200, {
          'data': [_scheduleJson]
        });
      }
      if (r.url.path.endsWith('/medications/today')) {
        return _json(200, {
          'slots': [
            {
              'schedule_id': 'sched-1',
              'medication_name': 'Bisoprolol',
              'dose': '5 mg',
              'slot_at': slotAt.toIso8601String(),
              'status': 'pending',
            }
          ],
        });
      }
      return _json(200, {});
    });

    FallGuardService.setNativeAlertHandlers(
      onCancel: () async => true,
      onSendNow: () async {},
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<MedicationProvider>.value(
        value: MedicationProvider(api: ApiService(client)),
        child: const MaterialApp(
          home: DoseReminderWatcher(
            child: Scaffold(body: Center(child: Text('Beranda'))),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.byType(MedicationReminderOverlay), findsOneWidget);

    // Native MedReminderActivity answers the same slot -> Flutter closes the
    // stale overlay immediately, and native persists the handled key.
    final nativeHandled = <String>[
      MedicationReminderService.slotKey('sched-1', slotAt),
    ];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('valerion/fall_guard'),
      (call) async {
        if (call.method == 'getHandledMedReminders') return nativeHandled;
        return true;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('valerion/fall_guard'), null);
    });

    final codec = const StandardMethodCodec();
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'valerion/fall_guard',
      codec.encodeMethodCall(MethodCall('medReminderHandled', {
        'scheduleId': 'sched-1',
        'slotEpochSec': slotAt.toUtc().millisecondsSinceEpoch ~/ 1000,
      })),
      (_) {},
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(MedicationReminderOverlay), findsNothing);

    // A fresh DoseReminderWatcher (simulating opening Cek Obat right after,
    // even with cleared in-memory _shown) must NOT show the handled slot again.
    DoseReminderWatcherState.resetForTest();
    await MedicationReminderService.refreshHandledKeys();
    await tester.pumpWidget(
      ChangeNotifierProvider<MedicationProvider>.value(
        value: MedicationProvider(api: ApiService(client)),
        child: const MaterialApp(
          home: DoseReminderWatcher(
            child: Scaffold(body: Center(child: Text('Cek Obat'))),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
    expect(find.byType(MedicationReminderOverlay), findsNothing);
  });
}
