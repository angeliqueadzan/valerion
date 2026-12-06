import 'dart:async';

import 'package:flutter/foundation.dart';

import '../model/adherence_report.dart';
import '../model/medication.dart';
import '../model/today_medication.dart';
import '../service/api_service.dart';
import '../service/medication_reminder_service.dart';

/// MedAlert state. Fully deterministic — no AI anywhere in this module
/// (AGENTS.md <medalert>).
class MedicationProvider extends ChangeNotifier {
  // Injectable for tests (widget tests feed a MockClient); production uses
  // the shared default instance.
  final ApiService _api;
  MedicationProvider({ApiService? api}) : _api = api ?? ApiService();

  List<MedicationSchedule> _schedules = [];
  bool _loading = false;
  String? _error;

  List<MedicationSchedule> get schedules => _schedules;
  bool get loading => _loading;
  String? get error => _error;

  Future<void> fetchSchedules() async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final resp = await _api.get('/medications');
      final list = resp['data'] as List? ?? [];
      _schedules =
          list.map((e) => MedicationSchedule.fromJson(e as Map<String, dynamic>)).toList();
      // Keep the device's scheduled reminders equal to the server's list.
      // Only on success: a failed fetch must not wipe working reminders.
      unawaited(MedicationReminderService.sync(_schedules));
    } on ApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'Gagal memuat jadwal obat.';
    }
    _loading = false;
    notifyListeners();
  }

  // Schedule creation is Guardian-only and lives in
  // screen/guardian/guardian_medication_screen.dart: it needs an explicit
  // heart_warrior_id (a Guardian may have several HWs), which this
  // HW-side provider never has.

  /// FR-21 dashboard card: today's slots with derived statuses. Scope follows
  /// the backend: a Guardian passes the selected HW; a HW passes null/empty.
  Future<TodayMedicationStatus> fetchToday(String? heartWarriorId) async {
    final q = heartWarriorId == null || heartWarriorId.isEmpty
        ? ''
        : '?heart_warrior_id=$heartWarriorId';
    return TodayMedicationStatus.fromJson(await _api.get('/medications/today$q'));
  }

  /// FR-12 clinical report grid. Scope follows the backend: a Guardian passes
  /// the selected HW; a HW passes null/empty and reads its own report.
  Future<AdherenceReport> fetchReport({
    String? heartWarriorId,
    String period = 'week',
  }) async {
    final q = StringBuffer('/medications/report?period=$period');
    if (heartWarriorId != null && heartWarriorId.isNotEmpty) {
      q.write('&heart_warrior_id=$heartWarriorId');
    }
    return AdherenceReport.fromJson(await _api.get(q.toString()));
  }

  /// Heart Warrior confirms a dose taken. [slotAt] names the dose being
  /// confirmed; without it the backend picks today's nearest slot.
  Future<AdherenceRecord?> recordAdherence(String scheduleId,
      {DateTime? slotAt}) async {
    try {
      final resp = await _api.post('/medications/$scheduleId/adherence', {
        if (slotAt != null) 'scheduled_for': slotAt.toUtc().toIso8601String(),
      });
      return AdherenceRecord.fromJson(resp);
    } on ApiException catch (e) {
      _error = e.message;
      notifyListeners();
      return null;
    }
  }

  /// Late-dose guidance (take now vs skip) for a schedule.
  Future<Map<String, dynamic>> adherenceInstruction(String scheduleId) {
    return _api.get('/medications/$scheduleId/adherence-instruction');
  }
}
