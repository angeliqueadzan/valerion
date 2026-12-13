import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../model/medication.dart';
import 'fall_guard_service.dart';

/// Keeps one daily reminder alarm per (medication, dose time) on the
/// Heart Warrior's own device, so the reminder fires offline and while the
/// app is closed. Fully deterministic — no AI, no server round-trip at fire
/// time (MedAlert module).
///
/// The OS owns the alarms once scheduled; this class only keeps them equal to
/// the latest schedule list ([sync] = cancel all, then re-create).
class MedicationReminderService {
  MedicationReminderService._();

  static final _plugin = FlutterLocalNotificationsPlugin();

  /// Native alarm owner (MainActivity "syncMedReminders" -> MedReminder.kt).
  static const _native = MethodChannel('valerion/fall_guard');
  static bool _initialized = false;

  static bool _silent = false;
  static List<MedicationSchedule> _lastSchedules = const [];

  // The OS keeps the alarms across process death, so the schedule list has to
  // survive it too. Without this cache, Silent Mode could only re-schedule
  // reminders in the session that created them — the toggle would look active
  // while the already-scheduled reminders kept sounding (FR-25). This is a
  // scheduling cache, never the source of truth: the backend owns the schedule.
  static const _kSchedulesKey = 'valerion.medReminder.schedules';
  static const _kHandledKey = 'valerion.medReminder.handled';
  static const _handledRetentionMs = 48 * 3600 * 1000;

  static final _firedController =
      StreamController<({String scheduleId, DateTime slotAt})>.broadcast();
  static final _handledController = StreamController<String>.broadcast();
  static final _snoozedController = StreamController<String>.broadcast();
  static final Set<String> _handledCache = {};
  static bool _bridgeBound = false;

  static Stream<({String scheduleId, DateTime slotAt})> get onFired =>
      _firedController.stream;
  static Stream<String> get onHandled => _handledController.stream;
  static Stream<String> get onSnoozed => _snoozedController.stream;

  /// Canonical slot identifier matching MedReminderScheduler.slotKey in Kotlin.
  static String slotKey(String scheduleId, DateTime slotAt) =>
      '$scheduleId|${slotAt.toUtc().millisecondsSinceEpoch ~/ 60000}';

  static String slotKeyFromEpochSec(String scheduleId, int slotEpochSec) =>
      '$scheduleId|${slotEpochSec ~/ 60}';

  static void ensureBridgeBound() {
    if (_bridgeBound) return;
    _bridgeBound = true;
    FallGuardService.onMedReminderFired = (scheduleId, slotEpochSec, _) {
      final slotAt = DateTime.fromMillisecondsSinceEpoch(
        slotEpochSec * 1000,
        isUtc: true,
      ).toLocal();
      _firedController.add((scheduleId: scheduleId, slotAt: slotAt));
    };
    FallGuardService.onMedReminderHandled = (scheduleId, slotEpochSec) {
      final key = slotKeyFromEpochSec(scheduleId, slotEpochSec);
      _handledCache.add(key);
      _handledController.add(key);
    };
    FallGuardService.onMedReminderSnoozed = (scheduleId, slotEpochSec) {
      _snoozedController.add(slotKeyFromEpochSec(scheduleId, slotEpochSec));
    };
    unawaited(refreshHandledKeys());
  }

  /// Synchronous snapshot of handled slot keys in this session / synced from
  /// native so hot checks never add extra async hops.
  static Set<String> get handledCache => Set.unmodifiable(_handledCache);

  /// Pulls handled slot keys from native storage (and local prefs) into
  /// [_handledCache].
  static Future<Set<String>> refreshHandledKeys() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      _handledCache
          .addAll(_decodePrunedHandled(prefs.getString(_kHandledKey), nowMs).keys);
    } catch (_) {}
    try {
      final nativeKeys =
          await _native.invokeListMethod<String>('getHandledMedReminders');
      if (nativeKeys != null) {
        _handledCache.addAll(nativeKeys);
      }
    } catch (_) {
      // No native side (tests, non-Android).
    }
    return handledCache;
  }

  /// Marks a dose slot handled across both Flutter and native Android so
  /// neither side re-opens the reminder for the same slot, and cancels any
  /// lingering OS notification.
  static Future<void> markHandled(String scheduleId, DateTime slotAt) async {
    final key = slotKey(scheduleId, slotAt);
    _handledCache.add(key);
    _handledController.add(key);
    try {
      final prefs = await SharedPreferences.getInstance();
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final map = _decodePrunedHandled(prefs.getString(_kHandledKey), nowMs);
      map[key] = nowMs;
      await prefs.setString(_kHandledKey, jsonEncode(map));
    } catch (e) {
      debugPrint('[MedReminder] handled persist failed: $e');
    }
    try {
      await _native.invokeMethod('markMedReminderHandled', {
        'scheduleId': scheduleId,
        'slotEpochSec': slotAt.toUtc().millisecondsSinceEpoch ~/ 1000,
      });
    } catch (_) {
      // No native side (tests, non-Android).
    }
  }

  /// Snoozing needs the native alarm owner, which only Android has. Tests on a
  /// desktop host set this to reach their mocked channel.
  @visibleForTesting
  static bool? debugHasNativeAlarms;

  static bool get _hasNativeAlarms {
    if (debugHasNativeAlarms != null) return debugHasNativeAlarms!;
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  /// "LEWATI / NANTI": asks the native alarm owner to remind this slot again.
  /// Returns false when no further reminder will come (used up, or no native
  /// side); the slot is then marked handled so it does not reappear.
  static Future<bool> snooze(String scheduleId, DateTime slotAt) async {
    var again = false;
    try {
      if (_hasNativeAlarms) {
        again = await _native.invokeMethod<bool>('snoozeMedReminder', {
            'scheduleId': scheduleId,
            'slotEpochSec': slotAt.toUtc().millisecondsSinceEpoch ~/ 1000,
          }) ??
          false;
      }
    } catch (_) {
      // No native side (tests, non-Android).
    }
    if (!again) await markHandled(scheduleId, slotAt);
    return again;
  }

  /// Slots waiting for their next reminder. Not cached: each entry expires.
  static Future<Set<String>> snoozedKeys() async {
    if (!_hasNativeAlarms) return const {};
    try {
      final keys =
          await _native.invokeListMethod<String>('getSnoozedMedReminders');
      return keys?.toSet() ?? const {};
    } catch (_) {
      return const {};
    }
  }

  /// Returns handled slot keys: on Android refreshes from native storage first
  /// so a slot answered while the Flutter engine was dead is never repeated.
  static Future<Set<String>> handledKeys() async {
    var isAndroid = false;
    try {
      isAndroid = Platform.isAndroid;
    } catch (_) {}
    if (isAndroid) {
      return refreshHandledKeys();
    }
    return handledCache;
  }

  static Map<String, int> _decodePrunedHandled(String? raw, int nowMs) {
    final out = <String, int>{};
    if (raw == null || raw.isEmpty) return out;
    final cutoff = nowMs - _handledRetentionMs;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        decoded.forEach((k, v) {
          final ts = (v as num?)?.toInt() ?? 0;
          if (ts >= cutoff) out[k.toString()] = ts;
        });
      }
    } catch (_) {}
    return out;
  }

  /// Persists only the fields needed to recreate the notification; adherence
  /// history is deliberately not stored here.
  @visibleForTesting
  static Future<void> persistSchedules(
      List<MedicationSchedule> schedules) async {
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
  ///
  /// Since 2026-11-27 (problem 2) the alarms are owned natively
  /// (MedReminder.kt): at fire time they open a full-screen reminder screen,
  /// step aside for a fall countdown and can be re-synced by an FCM push
  /// while Dart is not running. This method only hands the list down. Silent
  /// Mode is read natively at fire time, so it needs no re-schedule.
  static Future<void> sync(List<MedicationSchedule> schedules) async {
    _lastSchedules = List.unmodifiable(schedules);
    await persistSchedules(schedules);
    try {
      await _native.invokeMethod('syncMedReminders', {
        'schedules': [
          for (final s in schedules)
            {
              'id': s.id,
              'name': s.medicationName,
              'dose': s.dose,
              'meal_label': s.mealTimingLabel,
              'times': s.times,
            },
        ],
      });
    } catch (e) {
      // No native side (tests, non-Android): reminders are simply off.
      debugPrint('[MedReminder] native sync unavailable: $e');
    }
    await _clearLegacyPluginAlarms();
  }

  /// Builds before 2026-11-27 scheduled daily notifications through
  /// flutter_local_notifications. Left alone they would fire next to the
  /// native reminder, so they are cancelled on every sync.
  static Future<void> _clearLegacyPluginAlarms() async {
    if (!await _ensureInitialized()) return;
    try {
      await _plugin.cancelAllPendingNotifications();
    } catch (e) {
      debugPrint('[MedReminder] legacy cleanup failed: $e');
    }
  }

  /// Removes every reminder (logout: the next user must not inherit them).
  static Future<void> cancelAll() async {
    _lastSchedules = const [];
    _handledCache.clear();
    // Clear the cache before the plugin check: even if notifications are
    // unavailable, the next account must not inherit this one's schedule.
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kSchedulesKey);
      await prefs.remove(_kHandledKey);
    } catch (e) {
      debugPrint('[MedReminder] cache clear failed: $e');
    }
    try {
      await _native.invokeMethod('clearMedReminders');
    } catch (e) {
      debugPrint('[MedReminder] native clear unavailable: $e');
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
