import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valerion_app/model/medication.dart';
import 'package:valerion_app/service/medication_reminder_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MedicationReminderService.nextOccurrence', () {
    final now = DateTime(2026, 11, 12, 8, 0);

    final cases = <String, DateTime?>{
      // later today
      '09:30': DateTime(2026, 11, 12, 9, 30),
      // already passed -> tomorrow
      '07:00': DateTime(2026, 11, 13, 7, 0),
      // exactly now is not "after now" -> tomorrow, never a past instant
      '08:00': DateTime(2026, 11, 13, 8, 0),
      '23:59': DateTime(2026, 11, 12, 23, 59),
      // malformed slots are skipped, not crashed on
      '24:00': null,
      '12:60': null,
      '8': null,
      'ab:cd': null,
      '': null,
    };

    cases.forEach((input, expected) {
      test('"$input" -> $expected', () {
        expect(MedicationReminderService.nextOccurrence(input, now), expected);
      });
    });
  });

  // S-05: the OS keeps its alarms across process death, so the list used to
  // re-schedule them must survive too. Otherwise Silent Mode only works in the
  // session that created the reminders.
  group('MedicationReminderService schedule cache', () {
    const schedules = [
      MedicationSchedule(
        id: 'med-1',
        heartWarriorId: 'hw-1',
        medicationName: 'Bisoprolol',
        dose: '5 mg',
        times: ['08:00', '20:00'],
        mealTiming: 'after_meal',
        fallRiskLevel: 'high',
      ),
      MedicationSchedule(
        id: 'med-2',
        heartWarriorId: 'hw-1',
        medicationName: 'Furosemide',
        dose: '40 mg',
        times: ['07:00'],
        mealTiming: 'before_meal',
      ),
    ];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await MedicationReminderService.cancelAll();
    });

    test('persisted schedules round-trip with every field needed to re-schedule',
        () async {
      await MedicationReminderService.persistSchedules(schedules);
      final loaded = await MedicationReminderService.loadPersistedSchedules();

      expect(loaded, hasLength(2));
      expect(loaded.first.id, 'med-1');
      expect(loaded.first.medicationName, 'Bisoprolol');
      expect(loaded.first.times, ['08:00', '20:00']);
      expect(loaded.first.mealTimingLabel, 'diminum sesudah makan');
      expect(loaded.last.fallRiskLevel, 'none');
    });

    test('setSilent recovers the cache after a process restart', () async {
      await MedicationReminderService.persistSchedules(schedules);
      // The test starts with an empty in-memory list, the same state as a new
      // process before the medication screen has been opened.
      expect(MedicationReminderService.cachedSchedules, isEmpty);

      await MedicationReminderService.setSilent(true);

      expect(
        MedicationReminderService.cachedSchedules,
        hasLength(2),
        reason: 'setSilent must load the persisted list, or it has nothing to '
            're-schedule and the toggle has no effect',
      );
      await MedicationReminderService.setSilent(false);
    });

    test('cancelAll clears the cache so the next account inherits nothing',
        () async {
      await MedicationReminderService.persistSchedules(schedules);
      expect(await MedicationReminderService.loadPersistedSchedules(),
          isNotEmpty);

      await MedicationReminderService.cancelAll();

      expect(MedicationReminderService.cachedSchedules, isEmpty);
      expect(
        await MedicationReminderService.loadPersistedSchedules(),
        isEmpty,
        reason: 'a logged-out Heart Warrior must not leave reminders behind',
      );
    });

    test('corrupt cache is ignored instead of crashing the screen', () async {
      SharedPreferences.setMockInitialValues(
          {'valerion.medReminder.schedules': 'not-json'});

      expect(await MedicationReminderService.loadPersistedSchedules(), isEmpty);
    });
  });
}
