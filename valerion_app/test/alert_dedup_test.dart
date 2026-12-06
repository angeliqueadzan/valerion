import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/service/alert_notification_service.dart';

/// FCM delivery is at-least-once, so the same event can arrive twice. These
/// tests pin the de-duplication contract used by the foreground alert path.
void main() {
  test('an event is shown once and suppressed on redelivery', () {
    final dedup = EventDeduper();
    expect(dedup.firstSighting('evt-1'), true);
    expect(dedup.firstSighting('evt-1'), false);
  });

  test('a schedule-sync push is never rendered as a notification', () async {
    AlertNotificationService.deduper.clear();
    await AlertNotificationService.showForMessage(const RemoteMessage(data: {
      'type': 'medication_schedule_changed',
      'event_id': 'evt-sync',
      'title': '',
      'body': '',
    }));
    // The render path records the event id first; nothing recorded means the
    // message was dropped before reaching the notification plugin.
    expect(AlertNotificationService.deduper.length, 0);
  });

  test('an empty event id is never suppressed', () {
    final dedup = EventDeduper();
    // Messages sent before the S-06 envelope have no event_id; hiding them
    // would hide a real alert.
    expect(dedup.firstSighting(''), true);
    expect(dedup.firstSighting(''), true);
  });

  test('the cache is bounded and evicts the oldest event', () {
    final dedup = EventDeduper(maxEntries: 3);
    for (final id in ['a', 'b', 'c']) {
      expect(dedup.firstSighting(id), true);
    }
    expect(dedup.firstSighting('d'), true);
    expect(dedup.length, 3, reason: 'the cache must not grow without limit');
    // 'a' aged out, so it is treated as new again.
    expect(dedup.firstSighting('a'), true);
  });

  test('clear() forgets every event', () {
    final dedup = EventDeduper();
    dedup.firstSighting('evt-1');
    dedup.clear();
    expect(dedup.length, 0);
    expect(dedup.firstSighting('evt-1'), true);
  });
}
