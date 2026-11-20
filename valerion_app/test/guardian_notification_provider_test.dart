import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valerion_app/provider/guardian_notification_provider.dart';
import 'package:valerion_app/screen/guardian/notification_screen.dart';
import 'package:valerion_app/service/api_service.dart';

/// Item 2: GuardianNotificationProvider is the single source of truth for the
/// inbox tab AND the dashboard unread badge — mark-read must flow to the
/// badge without a refetch, and load() must parse the FR-08 feed shape.
http.Response _json(int status, [Map<String, dynamic> body = const {'ok': true}]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

const _feed = {
  'data': [
    {
      'id': 'n-1',
      'type': 'sos',
      'title': 'SOS Darurat',
      'detail': 'Pasien membutuhkan bantuan.',
      'created_at': '2026-11-22T08:00:00Z',
      'read_at': null,
    },
    {
      'id': 'n-2',
      'type': 'low_battery',
      'title': 'Baterai Heart Warrior lemah',
      'detail': 'Baterai 12%.',
      'created_at': '2026-11-22T07:00:00Z',
      'read_at': '2026-11-22T07:30:00Z',
    },
  ],
  'derived': [
    {
      'schedule_id': 'sched-1',
      'heart_warrior_id': 'hw-1',
      'medication_name': 'Bisoprolol',
      'slot_at': '2026-11-22T08:00:00Z',
    }
  ],
  'unread_count': 1,
};

void main() {
  late List<String> patchedPaths;

  setUp(() {
    ApiService.resetForTest();
    ApiService.authToken = 'test-token';
    patchedPaths = [];
  });
  tearDown(ApiService.resetForTest);

  GuardianNotificationProvider _provider(http.Client client) =>
      GuardianNotificationProvider(api: ApiService(client));

  test('load parses the feed: data, derived, unread_count', () async {
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/guardian/notifications')) {
        return _json(200, _feed);
      }
      return _json(404);
    });
    final p = _provider(client);

    await p.load();

    expect(p.error, isNull);
    expect(p.data, hasLength(2));
    expect(p.derived, hasLength(1));
    expect(p.unreadCount, 1);
    expect(p.data.first.isUnread, isTrue);
    expect(p.data[1].isUnread, isFalse);
  });

  test('markRead decrements unreadCount optimistically and PATCHes', () async {
    var patchCalls = 0;
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/guardian/notifications')) {
        return _json(200, _feed);
      }
      if (r.url.path.endsWith('/read') && r.method == 'PATCH') {
        patchCalls++;
        patchedPaths.add(r.url.path);
        return _json(200);
      }
      return _json(404);
    });
    final p = _provider(client);
    await p.load();

    await p.markRead(p.data.first);

    expect(p.unreadCount, 0, reason: 'the badge must drop without a refetch');
    expect(patchCalls, 1);
    expect(patchedPaths.single, contains('n-1/read'));
  });

  test('markAllRead zeroes the badge and PATCHes once', () async {
    var patchCalls = 0;
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/guardian/notifications')) {
        return _json(200, _feed);
      }
      if (r.url.path.endsWith('read-all')) {
        patchCalls++;
        return _json(200);
      }
      return _json(404);
    });
    final p = _provider(client);
    await p.load();

    await p.markAllRead();

    expect(p.unreadCount, 0);
    expect(p.data.every((n) => !n.isUnread), isTrue);
    expect(patchCalls, 1);
  });

  test('load failure surfaces an error state instead of stale data confusion',
      () async {
    final client = MockClient((r) async => _json(500, {'error': 'db down'}));
    final p = _provider(client);

    await p.load();

    expect(p.error, isNotNull);
    expect(p.loading, isFalse);
  });

  // Fix 1 (self-review finding #1): selecting the inbox tab must issue
  // exactly ONE GET. The dashboard's _selectTab calls
  // NotificationScreenState.refresh(), which routes through
  // GuardianNotificationProvider.load() — this widget test pins that
  // refresh() is a single fetch, so one tab selection never doubles.
  testWidgets('one GET per inbox tab selection (refresh)', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var getCalls = 0;
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/guardian/notifications')) {
        getCalls++;
        return _json(200, _feed);
      }
      return _json(404);
    });
    final provider = GuardianNotificationProvider(api: ApiService(client));

    await tester.pumpWidget(
      ChangeNotifierProvider<GuardianNotificationProvider>.value(
        value: provider,
        child: const MaterialApp(home: NotificationScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final afterInit = getCalls; // the initState post-frame load

    final state = tester.state<NotificationScreenState>(
        find.byType(NotificationScreen));
    await state.refresh(); // simulates ONE inbox tab selection
    await tester.pumpAndSettle();

    expect(getCalls - afterInit, 1,
        reason: 'one tab selection = exactly one GET, not two');
  });

  // Fix 2 (self-review finding #2): the dashboard initState and the inbox
  // screen initState both call load() on the same first frame — the
  // single-flight guard must collapse them into one GET, then release so a
  // LATER load() fetches again.
  test('concurrent load() calls collapse to a single GET, then release',
      () async {
    var getCalls = 0;
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/guardian/notifications')) {
        getCalls++;
        return _json(200, _feed);
      }
      return _json(404);
    });
    final p = _provider(client);

    final f1 = p.load();
    final f2 = p.load(); // same first frame — must not issue a second GET
    await Future.wait([f1, f2]);

    expect(getCalls, 1, reason: 'the in-flight guard collapses the double call');
    expect(p.data, hasLength(2), reason: 'both callers still see the feed');

    await p.load(); // guard released: a NEW load fetches again
    expect(getCalls, 2, reason: 'the guard must release after completion');
    expect(p.unreadCount, 1);
  });
}
