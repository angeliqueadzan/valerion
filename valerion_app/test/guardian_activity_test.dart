import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/model/guardian_activity.dart';

ActivityItem _item(String type) => ActivityItem(
    type: type, title: '', detail: '', timestamp: DateTime(2026, 11, 15));

void main() {
  // Severity drives the timeline colour (red / yellow / green). A dismissed
  // fall detection (FR-05) must never be painted as an active danger.
  group('ActivityItem severity', () {
    final cases = <String, ({bool danger, bool warning})>{
      'sos': (danger: true, warning: false),
      'fall_detected': (danger: true, warning: false),
      'yellow_alert': (danger: false, warning: true),
      'missed_dose': (danger: false, warning: true),
      'fall_cancelled': (danger: false, warning: false),
      'medication': (danger: false, warning: false),
    };

    cases.forEach((type, want) {
      test(type, () {
        final item = _item(type);
        expect(item.isDanger, want.danger);
        expect(item.isWarning, want.warning);
      });
    });
  });
}
