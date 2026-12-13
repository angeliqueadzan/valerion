import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/model/guardian_notification.dart';

void main() {
  // FR-08 feed contract: stored events in `data`, derived missed doses in
  // `derived`, and a badge count that only covers stored events.
  group('GuardianNotificationFeed.fromJson', () {
    test('parses data, derived, and server unread count', () {
      final feed = GuardianNotificationFeed.fromJson({
        'data': [
          {
            'id': 'n1',
            'type': 'sos',
            'title': 'SOS Darurat',
            'detail': 'Budi membutuhkan bantuan segera.',
            'created_at': '2026-11-16T08:00:00Z',
            'read_at': '2026-11-16T08:05:00Z',
          },
          {
            'id': 'n2',
            'type': 'bantuan',
            'title': 'Permintaan Bantuan',
            'detail': 'Heart Warrior Anda meminta untuk dihubungi.',
            'created_at': '2026-11-16T09:00:00Z',
          },
        ],
        'derived': [
          {
            'schedule_id': 's1',
            'heart_warrior_id': 'hw1',
            'medication_name': 'Bisoprolol',
            'slot_at': '2026-11-16T01:00:00Z',
          },
        ],
        'unread_count': 1,
      });

      expect(feed.data, hasLength(2));
      expect(feed.data[0].type, 'sos');
      expect(feed.data[0].isUnread, isFalse);
      expect(feed.data[1].type, 'bantuan');
      expect(feed.data[1].isUnread, isTrue);

      expect(feed.derived, hasLength(1));
      expect(feed.derived.single.medicationName, 'Bisoprolol');
      expect(feed.derived.single.scheduleId, 's1');

      // Server value wins: derived items are not events, so they never raise
      // the badge above the number of unread stored rows.
      expect(feed.unreadCount, 1);
    });

    test('empty feed is safe', () {
      final feed = GuardianNotificationFeed.fromJson({});

      expect(feed.data, isEmpty);
      expect(feed.derived, isEmpty);
      expect(feed.unreadCount, 0);
    });

    test('unread count falls back to unread data rows when absent', () {
      final feed = GuardianNotificationFeed.fromJson({
        'data': [
          {
            'id': 'n1',
            'type': 'sos',
            'title': 'SOS Darurat',
            'detail': '',
            'created_at': '2026-11-16T08:00:00Z',
          },
          {
            'id': 'n2',
            'type': 'sos',
            'title': 'SOS Darurat',
            'detail': '',
            'created_at': '2026-11-16T08:00:00Z',
            'read_at': '2026-11-16T08:01:00Z',
          },
        ],
      });

      expect(feed.unreadCount, 1);
    });

    test('parses hw_id and hw_name on stored events and derived doses, tolerant when absent', () {
      final feed = GuardianNotificationFeed.fromJson({
        'data': [
          {
            'id': 'n1',
            'hw_id': 'hw-1',
            'hw_name': 'Ibu Siti',
            'type': 'yellow_alert',
            'title': 'Yellow Alert',
            'detail': 'Pusing',
            'created_at': '2026-12-13T08:00:00Z',
          },
          {
            'id': 'n2',
            'type': 'bantuan',
            'title': 'Permintaan Bantuan',
            'detail': 'Legacy row without hw fields',
            'created_at': '2026-12-13T08:05:00Z',
          },
        ],
        'derived': [
          {
            'schedule_id': 's1',
            'heart_warrior_id': 'hw-2',
            'hw_name': 'Pak Budi',
            'medication_name': 'Bisoprolol',
            'slot_at': '2026-12-13T01:00:00Z',
          },
        ],
        'unread_count': 2,
      });

      expect(feed.data[0].hwId, 'hw-1');
      expect(feed.data[0].hwName, 'Ibu Siti');
      expect(feed.data[1].hwId, '');
      expect(feed.data[1].hwName, '');
      expect(feed.derived.single.hwName, 'Pak Budi');
    });
  });
}
