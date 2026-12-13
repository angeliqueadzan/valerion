import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valerion_app/config/theme.dart';
import 'package:valerion_app/provider/guardian_notification_provider.dart';
import 'package:valerion_app/screen/guardian/hw_health_form_screen.dart';
import 'package:valerion_app/screen/guardian/notification_screen.dart';
import 'package:valerion_app/service/api_service.dart';

http.Response _json(int status, [Map<String, dynamic> body = const {'ok': true}]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

const _sampleFeed = {
  'data': [
    {
      'id': 'notif-sos-1',
      'hw_id': 'hw-1',
      'hw_name': 'Angelique Adzan',
      'type': 'sos',
      'title': 'SOS Darurat',
      'detail': 'Angelique Adzan membutuhkan bantuan segera.',
      'created_at': '2026-11-23T08:30:00Z',
      'read_at': null,
    },
    {
      'id': 'notif-yellow-1',
      'hw_id': 'hw-2',
      'hw_name': 'Pak Budi',
      'type': 'yellow_alert',
      'title': 'Yellow Alert',
      'detail': 'Pusing berputar sejak bangun tidur',
      'created_at': '2026-11-23T07:15:00Z',
      'read_at': '2026-11-23T07:20:00Z',
    },
  ],
  'derived': [
    {
      'schedule_id': 'sched-1',
      'heart_warrior_id': 'hw-1',
      'hw_name': 'Angelique Adzan',
      'medication_name': 'Bisoprolol 5 mg',
      'slot_at': '2026-11-23T01:00:00Z',
    },
  ],
  'unread_count': 1,
};

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.resetForTest();
    ApiService.authToken = 'test-token';
  });
  tearDown(ApiService.resetForTest);

  group('ValerionTheme textTheme and TextField contrast', () {
    test('bodyLarge, bodyMedium, and labelLarge preserve darkText color', () {
      final textTheme = ValerionTheme.theme.textTheme;
      expect(textTheme.bodyLarge?.color, ValerionTheme.darkText);
      expect(textTheme.bodyMedium?.color, ValerionTheme.darkText);
      expect(textTheme.labelLarge?.color, ValerionTheme.darkText);
    });

    testWidgets('Login-shaped TextField and HwHealthFormScreen inputs use darkText',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ValerionTheme.theme,
          home: Scaffold(
            body: Column(
              children: [
                TextField(
                  style: const TextStyle(
                      fontSize: 20, color: ValerionTheme.darkText),
                  decoration: ValerionTheme.neumorphicInput(
                      hintText: '812 3456 7890'),
                ),
                TextField(
                  style: const TextStyle(fontSize: 20),
                  decoration: ValerionTheme.neumorphicInput(
                      hintText: 'Default bodyLarge fallback'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final editables =
          tester.widgetList<EditableText>(find.byType(EditableText)).toList();
      expect(editables, hasLength(2));
      for (final e in editables) {
        expect(e.style.color, ValerionTheme.darkText);
        expect(e.style.color, isNot(Colors.white));
      }

      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: ValerionTheme.theme,
          home: HwHealthFormScreen(
            heartWarriorId: 'hw-1',
            onSubmitted: () {},
          ),
        ),
      );
      await tester.pump();

      final healthEditables =
          tester.widgetList<EditableText>(find.byType(EditableText)).toList();
      expect(healthEditables, isNotEmpty);
      for (final e in healthEditables) {
        expect(e.style.color, ValerionTheme.darkText);
      }
    });
  });

  group('NotificationScreen tap-to-detail flow', () {
    testWidgets(
        'tapping unread SOS notification opens detail sheet, marks read, and navigates to Beranda',
        (tester) async {
      var berandaOpened = 0;
      String? openedHwId;
      final client = MockClient((r) async {
        if (r.url.path.endsWith('/guardian/notifications')) {
          return _json(200, _sampleFeed);
        }
        if (r.url.path.endsWith('/read') && r.method == 'PATCH') {
          return _json(200);
        }
        return _json(404);
      });
      final provider = GuardianNotificationProvider(api: ApiService(client));

      await tester.pumpWidget(
        ChangeNotifierProvider<GuardianNotificationProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: ValerionTheme.theme,
            home: Scaffold(
              body: NotificationScreen(
                onOpenBeranda: (hwId) {
                  berandaOpened++;
                  openedHwId = hwId;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(provider.unreadCount, 1);

      await tester.tap(find.text('SOS Darurat'));
      await tester.pumpAndSettle();

      // Unread item marked read immediately on tap.
      expect(provider.unreadCount, 0);

      // Detail bottom sheet shows category badge, guidance, and Beranda CTA.
      expect(find.text('SOS Darurat'), findsAtLeastNWidgets(2));
      expect(
          find.text('Angelique Adzan membutuhkan bantuan segera.'),
          findsAtLeastNWidgets(2));
      expect(
        find.textContaining('Segera hubungi Heart Warrior'),
        findsOneWidget,
      );
      expect(find.text('LIHAT DI BERANDA'), findsOneWidget);

      await tester.tap(find.text('LIHAT DI BERANDA'));
      await tester.pumpAndSettle();

      expect(berandaOpened, 1);
      expect(openedHwId, 'hw-1');
      expect(find.text('LIHAT DI BERANDA'), findsNothing);
    });

    testWidgets('tapping derived missed-dose card opens explanation sheet',
        (tester) async {
      final client = MockClient((r) async {
        if (r.url.path.endsWith('/guardian/notifications')) {
          return _json(200, _sampleFeed);
        }
        return _json(404);
      });
      final provider = GuardianNotificationProvider(api: ApiService(client));

      await tester.pumpWidget(
        ChangeNotifierProvider<GuardianNotificationProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: ValerionTheme.theme,
            home: const Scaffold(body: NotificationScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Dosis terlewat: Bisoprolol 5 mg'));
      await tester.pumpAndSettle();

      expect(find.text('Dosis Obat Terlewat'), findsOneWidget);
      expect(find.text('Bisoprolol 5 mg'), findsOneWidget);
      expect(
        find.textContaining('Heart Warrior belum mengonfirmasi dosis ini'),
        findsOneWidget,
      );
      expect(find.text('TUTUP'), findsOneWidget);

      await tester.tap(find.text('TUTUP'));
      await tester.pumpAndSettle();
      expect(find.text('Dosis Obat Terlewat'), findsNothing);
    });
  });
}
