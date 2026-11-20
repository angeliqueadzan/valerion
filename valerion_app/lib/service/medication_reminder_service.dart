import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import '../model/medication.dart';

/// Schedules one daily local notification per (medication, dose time) on the
/// Heart Warrior's own device, so the reminder fires offline and while the
/// app is closed. Fully deterministic — no AI, no server round-trip at fire
/// time (MedAlert module).
///
/// The OS owns the alarms once scheduled; this class only keeps them equal to
/// the latest schedule list ([sync] = cancel all, then re-create).
class MedicationReminderService {
  MedicationReminderService._();

  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  // Android notification channels are immutable once created, so "with
  // sound" and "silent" need two separate channels rather than one toggled.
  static const _channelId = 'valerion_med_reminder';
  static const _silentChannelId = 'valerion_med_reminder_silent';

  static bool _silent = false;
  static List<MedicationSchedule> _lastSchedules = const [];

  // The OS keeps the alarms across process death, so the schedule list has to
  // survive it too. Without this cache, Silent Mode could only re-schedule
  // reminders in the session that created them — the toggle would look active
  // while the already-scheduled reminders kept sounding (FR-25). This is a
  // scheduling cache, never the source of truth: the backend owns the schedule.
  static const _kSchedulesKey = 'valerion.medReminder.schedules';

  /// Persists only the fields needed to recreate the notification; adherence
  /// history is deliberately not stored here.
  @visibleForTesting
  static Future<void> persistSchedules(List<MedicationSchedule> schedules) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = schedules
          .map((s) => {
                'id': s.id,
                'heart_warrior_id': s.heartWarriorId,
                'medication_name': s.medicationName,
                'dose': s.dose,
                'times': s.times,
                'meal_timing': s.mealTiming,
                'fall_risk_level': s.fallRiskLevel,
              })
          .toList();
      await prefs.setString(_kSchedulesKey, jsonEncode(json));
    } catch (e) {
      // Never let local caching break the medication screen.
      debugPrint('[MedReminder] persist failed: $e');
    }
  }

  @visibleForTesting
  static Future<List<MedicationSchedule>> loadPersistedSchedules() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kSchedulesKey);
      if (raw == null || raw.isEmpty) return const [];
      final list = jsonDecode(raw) as List;
      return list
          .map((e) =>
              MedicationSchedule.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      debugPrint('[MedReminder] persisted schedules corrupt: $e');
      return const [];
    }
  }

  /// What is currently scheduled, in memory. Exposed so a test can prove that
  /// [setSilent] recovered the list after a process restart.
  @visibleForTesting
  static List<MedicationSchedule> get cachedSchedules => _lastSchedules;

  static Future<bool> _ensureInitialized() async {
    if (_initialized) return true;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
      _initialized = true;
    } catch (e) {
      // Unsupported platform / plugin missing: reminders are simply off.
      debugPrint('[MedReminder] init failed: $e');
    }
    return _initialized;
  }

  /// Silent Mode mutes the reminder tone (never the SOS alarm — that lives in
  /// FallAlarmService and is untouched). Re-applies to the alarms already
  /// scheduled, since the sound setting is baked into each one.
  static Future<void> setSilent(bool silent) async {
    if (_silent == silent) return;
    _silent = silent;
    // On a fresh process _lastSchedules is empty, so the list must come from
    // disk or the toggle has nothing to re-schedule.
    final schedules = _lastSchedules.isNotEmpty
        ? _lastSchedules
        : await loadPersistedSchedules();
    if (schedules.isNotEmpty) await sync(schedules);
  }

  /// Replaces every scheduled reminder with one per dose time in [schedules].
  /// O(n) in the number of dose times (a handful per patient). Best-effort:
  /// a scheduling failure must never break the medication screen.
  static Future<void> sync(List<MedicationSchedule> schedules) async {
    _lastSchedules = List.unmodifiable(schedules);
    if (!await _ensureInitialized()) return;

    try {
      await _plugin.cancelAll();

      final details = NotificationDetails(
        android: AndroidNotificationDetails(
          _silent ? _silentChannelId : _channelId,
          _silent ? 'Pengingat Obat (senyap)' : 'Pengingat Obat',
          channelDescription: 'Pengingat jadwal minum obat',
          importance: Importance.max,
          priority: Priority.high,
          playSound: !_silent,
          category: AndroidNotificationCategory.reminder,
        ),
      );

      var id = 0;
      for (final s in schedules) {
        for (final hhmm in s.times) {
          final next = nextOccurrence(hhmm, DateTime.now());
          if (next == null) continue; // malformed slot: skip, don't crash
          await _plugin.zonedSchedule(
            id: id++,
            title: 'Waktunya minum obat',
            body: '${s.medicationName} — ${s.dose}, ${s.mealTimingLabel}',
            // Converted to a UTC instant so no timezone database/lookup is
            // needed. Correct while the device's UTC offset is stable
            // (Indonesia has no DST); every app open re-syncs anyway.
            scheduledDate: tz.TZDateTime.from(next, tz.UTC),
            notificationDetails: details,
            // Inexact on purpose: exact alarms need a special Android 12+
            // permission. Doze may delay this by some minutes, well inside
            // the backend's +-30 min on-time window.
            androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
            // Repeat every day at the same time of day.
            matchDateTimeComponents: DateTimeComponents.time,
          );
        }
      }
      await persistSchedules(schedules);
    } catch (e) {
      debugPrint('[MedReminder] sync failed: $e');
    }
  }

  /// Removes every reminder (logout: the next user must not inherit them).
  static Future<void> cancelAll() async {
    _lastSchedules = const [];
    // Clear the cache before the plugin check: even if notifications are
    // unavailable, the next account must not inherit this one's schedule.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kSchedulesKey);
    } catch (e) {
      debugPrint('[MedReminder] cache clear failed: $e');
    }
    if (!await _ensureInitialized()) return;
    try {
      await _plugin.cancelAll();
    } catch (e) {
      debugPrint('[MedReminder] cancelAll failed: $e');
    }
  }

  /// Next local time matching "HH:MM" strictly after [now]; null when the
  /// slot is not a valid 24h time. Pure, so it is unit-testable.
  @visibleForTesting
  static DateTime? nextOccurrence(String hhmm, DateTime now) {
    final parts = hhmm.split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    var next = DateTime(now.year, now.month, now.day, h, m);
    if (!next.isAfter(now)) next = next.add(const Duration(days: 1));
    return next;
  }
}
