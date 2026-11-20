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
