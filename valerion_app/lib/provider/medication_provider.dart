import 'package:flutter/foundation.dart';

import '../model/medication.dart';
import '../service/api_service.dart';

/// MedAlert state. Fully deterministic — no AI anywhere in this module
/// (AGENTS.md <medalert>).
class MedicationProvider extends ChangeNotifier {
  final ApiService _api = ApiService();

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
    } on ApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'Gagal memuat jadwal obat.';
    }
    _loading = false;
    notifyListeners();
  }

  /// Guardian-only. The backend rejects the call for a HW (no linked HW).
  Future<void> createSchedule({
    required String medicationName,
    required String dose,
    required List<String> times,
    required String mealTiming,
    String fallRiskLevel = 'none',
  }) async {
    await _api.post('/medications', {
      'medication_name': medicationName,
      'dose': dose,
      'times': times,
      'meal_timing': mealTiming,
      'fall_risk_level': fallRiskLevel,
    });
    await fetchSchedules();
  }

  /// Heart Warrior confirms a dose taken.
  Future<AdherenceRecord?> recordAdherence(String scheduleId) async {
    try {
      final resp = await _api.post('/medications/$scheduleId/adherence', {});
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
