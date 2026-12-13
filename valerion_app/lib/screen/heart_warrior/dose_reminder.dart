import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/theme.dart';
import '../../model/medication.dart';
import '../../model/today_medication.dart';
import '../../provider/medication_provider.dart';
import '../../service/fcm_service.dart';
import '../../service/medication_reminder_service.dart';
import '../../widget/ios_widgets.dart';
import 'medication_reminder_overlay.dart';

/// In-app medication reminder for the screen it wraps: pops up a dose from its
/// slot time until [_window] later, unless it is already confirmed or handled.
/// Triggered immediately on native alarm fire, FCM schedule sync, resume,
/// mount, and a 30 s fallback poll.
class DoseReminderWatcher extends StatefulWidget {
  final Widget child;

  /// Receives today's statuses after every successful check.
  final ValueChanged<TodayMedicationStatus>? onToday;

  const DoseReminderWatcher({super.key, required this.child, this.onToday});

  @override
  State<DoseReminderWatcher> createState() => DoseReminderWatcherState();
}

class DoseReminderWatcherState extends State<DoseReminderWatcher>
    with WidgetsBindingObserver {
  static const _window = Duration(minutes: 60);
  static const _checkEvery = Duration(seconds: 30);

  /// Shared by every watcher: canonical slot keys (`scheduleId|epochMin`)
  /// already shown or answered in this session or native.
  static final Set<String> _shown = {};
  static String? _activeOverlayKey;
  static VoidCallback? _dismissActiveOverlay;

  @visibleForTesting
  static void resetForTest() {
    _shown.clear();
    _activeOverlayKey = null;
    _dismissActiveOverlay = null;
  }

  Timer? _timer;
  StreamSubscription<({String scheduleId, DateTime slotAt})>? _firedSub;
  StreamSubscription<String>? _handledSub;
  StreamSubscription<String>? _snoozedSub;
  StreamSubscription<void>? _schedSub;
  bool _checking = false;
  ({String? scheduleId, DateTime? slotAt})? _queuedCheck;

  @override
  void initState() {
    super.initState();
    MedicationReminderService.ensureBridgeBound();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => check());
    _timer = Timer.periodic(_checkEvery, (_) => check());
    _firedSub = MedicationReminderService.onFired.listen((ev) {
      check(firedScheduleId: ev.scheduleId, firedSlotAt: ev.slotAt);
    });
    _handledSub = MedicationReminderService.onHandled.listen((key) {
      _shown.add(key);
      if (_activeOverlayKey == key) {
        _dismissActiveOverlay?.call();
      }
    });
    _snoozedSub = MedicationReminderService.onSnoozed.listen((key) {
      if (_activeOverlayKey == key) {
        _dismissActiveOverlay?.call();
      }
      _shown.remove(key);
    });
    _schedSub = FcmService.onMedicationScheduleChanged.listen((_) async {
      if (!mounted) return;
      await context.read<MedicationProvider>().fetchSchedules();
      await check();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _firedSub?.cancel();
    _handledSub?.cancel();
    _snoozedSub?.cancel();
    _schedSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) check();
  }

  /// Refreshes today's statuses and shows the due dose, if any. When triggered
  /// directly by a native alarm fire ([firedScheduleId]/[firedSlotAt]), falls
  /// back to the cached schedule if offline or slightly ahead of server time.
  Future<void> check({String? firedScheduleId, DateTime? firedSlotAt}) async {
    if (!mounted || _activeOverlayKey != null) return;
    if (_checking) {
      _queuedCheck = (scheduleId: firedScheduleId, slotAt: firedSlotAt);
      return;
    }
    _checking = true;
    try {
      final provider = context.read<MedicationProvider>();
      TodayMedicationStatus? today;
      try {
        today = await provider.fetchToday(null);
        if (!mounted) return;
        widget.onToday?.call(today);
      } catch (e) {
        debugPrint('[Medication] today status unavailable: $e');
      }

      String? targetScheduleId;
      DateTime? targetSlotAt;

      final snoozed = await MedicationReminderService.snoozedKeys();
      if (!mounted) return;
      final dueDose =
          today != null ? _dueDose(today, DateTime.now(), snoozed) : null;
      if (dueDose != null) {
        targetScheduleId = dueDose.scheduleId;
        targetSlotAt = dueDose.slotAt;
      } else if (firedScheduleId != null && firedSlotAt != null) {
        final firedKey =
            MedicationReminderService.slotKey(firedScheduleId, firedSlotAt);
        final confirmedInToday = today?.slots.any((s) =>
                s.isConfirmed &&
                MedicationReminderService.slotKey(s.scheduleId, s.slotAt) ==
                    firedKey) ??
            false;
        if (!confirmedInToday && !_shown.contains(firedKey)) {
          targetScheduleId = firedScheduleId;
          targetSlotAt = firedSlotAt;
        }
      }

      if (targetScheduleId == null || targetSlotAt == null) return;
      final key =
          MedicationReminderService.slotKey(targetScheduleId, targetSlotAt);
      if (_shown.contains(key) || snoozed.contains(key)) return;

      final handled = await MedicationReminderService.handledKeys();
      _shown.addAll(handled);
      if (_shown.contains(key) || !mounted || _activeOverlayKey != null) {
        return;
      }

      var schedule = _scheduleFor(provider.schedules, targetScheduleId);
      if (schedule == null) {
        await provider.fetchSchedules();
        schedule = _scheduleFor(provider.schedules, targetScheduleId);
      }
      if (schedule == null && firedScheduleId != null) {
        final cached = await MedicationReminderService.loadPersistedSchedules();
        schedule = _scheduleFor(cached, targetScheduleId);
      }

      // Never stack the pop-up on another pop-up or page.
      if (schedule == null ||
          !mounted ||
          !(ModalRoute.of(context)?.isCurrent ?? true) ||
          _activeOverlayKey != null ||
          !_shown.add(key)) {
        return;
      }

      final due = schedule;
      final slotAt = targetSlotAt;
      var closed = false;
      _activeOverlayKey = key;

      void closeOverlay(BuildContext overlayCtx) {
        if (closed) return;
        closed = true;
        if (_activeOverlayKey == key) {
          _activeOverlayKey = null;
          _dismissActiveOverlay = null;
        }
        if (overlayCtx.mounted) Navigator.of(overlayCtx).pop();
      }

      final routeFuture = Navigator.of(context).push(
        MaterialPageRoute(
          builder: (overlayCtx) {
            _dismissActiveOverlay = () => closeOverlay(overlayCtx);
            return MedicationReminderOverlay(
              schedule: due,
              onTaken: () async {
                closeOverlay(overlayCtx);
                final ok = await confirmDose(context, due, slotAt: slotAt);
                if (ok) {
                  await MedicationReminderService.markHandled(due.id, slotAt);
                }
                await check();
              },
              onSnooze: () async {
                closeOverlay(overlayCtx);
                final again =
                    await MedicationReminderService.snooze(due.id, slotAt);
                // Forget it was shown, so the next reminder can pop up again.
                if (again) _shown.remove(key);
                if (!mounted) return;
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  SnackBar(
                    content: Text(again
                        ? 'Diingatkan lagi 10 menit lagi.'
                        : 'Tidak diingatkan lagi. Kalau sudah diminum, catat di Obat Saya.'),
                  ),
                );
              },
            );
          },
        ),
      );
      unawaited(routeFuture.whenComplete(() {
        closed = true;
        if (_activeOverlayKey == key) {
          _activeOverlayKey = null;
          _dismissActiveOverlay = null;
        }
      }));
    } finally {
      _checking = false;
      final queued = _queuedCheck;
      _queuedCheck = null;
      if (queued != null && mounted && _activeOverlayKey == null) {
        unawaited(check(
          firedScheduleId: queued.scheduleId,
          firedSlotAt: queued.slotAt,
        ));
      }
    }
  }

  MedicationSchedule? _scheduleFor(
      List<MedicationSchedule> list, String id) {
    for (final s in list) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// The most recent unconfirmed, not yet shown dose that is due at [now].
  /// O(n) over today's slots.
  TodayDose? _dueDose(
      TodayMedicationStatus today, DateTime now, Set<String> snoozed) {
    TodayDose? due;
    for (final d in today.slots) {
      final age = now.difference(d.slotAt);
      if (d.isConfirmed || age.isNegative || age > _window) continue;
      final key = MedicationReminderService.slotKey(d.scheduleId, d.slotAt);
      if (_shown.contains(key) || snoozed.contains(key)) continue;
      if (due == null || d.slotAt.isAfter(due.slotAt)) due = d;
    }
    return due;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Schedules whose confirmation POST is in flight.
final Set<String> _confirming = {};

/// Records one dose and tells the Heart Warrior the outcome. Returns true when
/// the adherence record was persisted on the backend.
Future<bool> confirmDose(BuildContext context, MedicationSchedule s,
    {DateTime? slotAt}) async {
  // A second tap while the first POST is in flight must not record twice.
  if (!_confirming.add(s.id)) return false;
  final provider = context.read<MedicationProvider>();
  final AdherenceRecord? record;
  try {
    record = await provider.recordAdherence(s.id, slotAt: slotAt);
  } finally {
    _confirming.remove(s.id);
  }
  if (!context.mounted) return record != null;
  // S-8: a null record means the POST failed (ApiException caught inside
  // the provider). Returning silently here lets the HW believe the dose
  // was recorded when it was not — adherence data loss without feedback.
  // Retrying is safe: the newest confirmation per slot wins on read
  // (backend adherence_derive.go).
  if (record == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
            'Dosis TIDAK tercatat. Periksa koneksi, lalu tekan SUDAH DIMINUM lagi.'),
        backgroundColor: ValerionTheme.coralRed,
      ),
    );
    return false;
  }

  if (record.status == 'late') {
    final instr = await provider.adherenceInstruction(s.id);
    if (!context.mounted) return true;
    final action = instr['action'] as String? ?? '';
    final message = instr['message'] as String? ?? '';
    await showValerionPage<void>(
      context,
      (ctx) => ValerionPage(
        icon: action == 'skip'
            ? Icons.skip_next_rounded
            : Icons.medication_rounded,
        iconColor: ValerionTheme.accentAmber,
        title: action == 'skip' ? 'Lewati Dosis Ini' : 'Minum Sekarang',
        message: message,
        actions: [
          DialogActionButton(
            label: 'MENGERTI',
            onPressed: () => Navigator.pop(ctx),
          ),
        ],
      ),
    );
  } else {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Tercatat: tepat waktu.'),
        backgroundColor: ValerionTheme.sageGreen,
      ),
    );
  }
  return true;
}
