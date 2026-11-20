import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/model/today_medication.dart';

TodayDose _dose(String status, int hour) => TodayDose(
      scheduleId: 's1',
      medicationName: 'Bisoprolol',
      dose: '5 mg',
      slotAt: DateTime(2026, 11, 16, hour),
      status: status,
    );

void main() {
  group('TodayMedicationStatus.fromJson', () {
    test('parses slots and summary from GET /medications/today', () {
      final st = TodayMedicationStatus.fromJson({
        'date': '2026-11-16',
        'slots': [
          {
            'schedule_id': 's1',
            'medication_name': 'Bisoprolol',
            'dose': '5 mg',
            'slot_at': '2026-11-16T08:00:00+07:00',
            'status': 'on_time',
          },
          {
            'schedule_id': 's1',
            'medication_name': 'Bisoprolol',
            'dose': '5 mg',
            'slot_at': '2026-11-16T20:00:00+07:00',
            'status': 'pending',
          },
        ],
        'summary': {
          'taken': 1,
          'late': 0,
          'missed': 0,
          'pending': 1,
          'total': 2,
        },
      });

      expect(st.date, '2026-11-16');
      expect(st.slots, hasLength(2));
      expect(st.slots.first.slotAt,
          DateTime.parse('2026-11-16T08:00:00+07:00').toLocal());
      expect(st.taken, 1);
      expect(st.pending, 1);
      expect(st.total, 2);
      expect(st.isEmpty, isFalse);
      expect(st.nextPending?.status, 'pending');
    });

    test('empty day is not a crash', () {
      final st = TodayMedicationStatus.fromJson({'date': '2026-11-16'});

      expect(st.slots, isEmpty);
      expect(st.isEmpty, isTrue);
      expect(st.total, 0);
      expect(st.nextPending, isNull);
    });

    test('summary falls back to counting slots when absent', () {
      final st = TodayMedicationStatus.fromJson({
        'slots': [
          {
            'schedule_id': 's1',
            'medication_name': 'Aspirin',
            'dose': '100 mg',
            'slot_at': '2026-11-16T08:00:00+07:00',
            'status': 'missed',
          },
          {
            'schedule_id': 's1',
            'medication_name': 'Aspirin',
            'dose': '100 mg',
            'slot_at': '2026-11-16T20:00:00+07:00',
            'status': 'pending',
          },
        ],
      });

      expect(st.taken, 0);
      expect(st.missed, 1);
      expect(st.pending, 1);
      expect(st.total, 2);
    });
  });

  group('nextPending', () {
    test('skips confirmed and missed doses and returns the earliest pending', () {
      final st = TodayMedicationStatus(
        date: '2026-11-16',
        slots: [
          _dose('missed', 8),
          _dose('on_time', 12),
          _dose('pending', 20),
        ],
        taken: 1,
        late: 0,
        missed: 1,
        pending: 1,
        total: 3,
      );

      expect(st.nextPending?.slotAt.hour, 20);
    });

    test('null when nothing is left today', () {
      final st = TodayMedicationStatus(
        date: '2026-11-16',
        slots: [_dose('late', 8)],
        taken: 1,
        late: 1,
        missed: 0,
        pending: 0,
        total: 1,
      );

      expect(st.nextPending, isNull);
      expect(st.slots.last.isConfirmed, isTrue);
    });
  });
}
