import 'dart:async';
import 'package:flutter/material.dart';
import '../model/emergency.dart';
import '../service/api_service.dart';
import '../service/battery_service.dart';

class EmergencyProvider extends ChangeNotifier {
  final ApiService _api = ApiService();
  final BatteryService _batteryService = BatteryService();

  List<EmergencyAlert> _alerts = [];
  bool _loading = false;
  String? _error;
  int _batteryLevel = 0;
  String _patientName = '';

  StreamSubscription<int>? _batterySub;

  // Guards against spamming the Guardian with one notification per poll while
  // the battery stays low. Reset once the device charges back above 30%.
  bool _lowBatteryNotified = false;
  static const int _lowBatteryThreshold = 20;
  static const int _lowBatteryResetThreshold = 30;

  List<EmergencyAlert> get alerts => _alerts;
  bool get loading => _loading;
  String? get error => _error;
  int get batteryLevel => _batteryLevel;
  String get patientName => _patientName;

  void setPatientName(String name) {
    _patientName = name;
  }

  /// Reads the device battery once and updates local state.
  Future<int> refreshBatteryLevel() async {
    try {
      _batteryLevel = await _batteryService.getBatteryLevel();
      notifyListeners();
    } catch (_) {
      // Battery unavailable (e.g. unsupported platform) — keep last known value.
    }
    return _batteryLevel;
  }

  /// Starts periodic battery polling. Call from the Heart Warrior side only:
  /// the low-battery notification is raised by the HW's own device for its
  /// linked Guardian.
  Future<void> startBatteryMonitoring() async {
    if (_batterySub != null) return;
    await refreshBatteryLevel();
    _checkLowBattery(_batteryLevel);

    _batterySub = _batteryService.batteryStream.listen((level) {
      _batteryLevel = level;
      notifyListeners();
      _checkLowBattery(level);
    });
  }

  void _checkLowBattery(int level) {
    if (level <= _lowBatteryThreshold && !_lowBatteryNotified) {
      _lowBatteryNotified = true;
      _sendLowBatteryNotification(level);
    } else if (level >= _lowBatteryResetThreshold && _lowBatteryNotified) {
      _lowBatteryNotified = false;
    }
  }

  Future<void> _sendLowBatteryNotification(int level) async {
    try {
      await _api.post('/guardian/notifications', {
        'type': 'low_battery',
        'title': 'Baterai Rendah',
        'detail': 'Baterai perangkat Heart Warrior tersisa $level%.',
      });
    } catch (_) {
      // Best-effort: a failed notification must not break the app. Allow a
      // retry on the next poll rather than latching the flag on failure.
      _lowBatteryNotified = false;
    }
  }

  /// Sends the Red Alert SOS. Retries once after a short delay on failure
  /// (transient network on the DARURAT path) and reports whether the alert
  /// was actually recorded server-side. Callers MUST surface `false` to the
  /// HW — a silent failure on this path is unacceptable.
  ///
  /// [source] must be one of `sos_manual`, `sos_auto_voice`, `fall_detected`
  /// (see backend SOSRequest). A fall-sourced SOS is what makes the backend
  /// write the `fall_events` row, so never default it away at call sites.
  Future<bool> triggerSOS(double lat, double lng,
      {double? accuracy, String source = 'sos_manual'}) async {
    _loading = true;
    _error = null;
    notifyListeners();

    await refreshBatteryLevel();

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _api.post('/emergency/sos', {
          'latitude': lat,
          'longitude': lng,
          'accuracy_meters': accuracy,
          'battery_level': _batteryLevel,
          'patient_name': _patientName,
          'source': source,
        });
        _loading = false;
        notifyListeners();
        return true;
      } catch (e) {
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(seconds: 3));
          continue;
        }
        _error = e.toString();
      }
    }

    _loading = false;
    notifyListeners();
    return false;
  }

  Future<void> triggerYellowAlert(double lat, double lng, {
    String triggerSource = 'button',
    String? symptoms,
  }) async {
    _loading = true;
    notifyListeners();

    try {
      await _api.post('/emergency/yellow-alert', {
        'latitude': lat,
        'longitude': lng,
        'trigger_source': triggerSource,
        'symptoms': symptoms,
      });
    } catch (e) {
      _error = e.toString();
    }

    _loading = false;
    notifyListeners();
  }

  /// heartWarriorId is required for a Guardian caller (a Guardian may have
  /// more than one linked HW) and unused for a HW caller viewing their own
  /// alerts.
  Future<void> fetchAlerts({String? heartWarriorId}) async {
    _loading = true;
    notifyListeners();

    try {
      final path = heartWarriorId != null
          ? '/emergency/alerts?heart_warrior_id=$heartWarriorId'
          : '/emergency/alerts';
      final resp = await _api.get(path);
      final list = resp['data'] as List? ?? [];
      _alerts = list.map((e) => EmergencyAlert.fromJson(e)).toList();
    } catch (e) {
      _error = e.toString();
    }

    _loading = false;
    notifyListeners();
  }

  Future<void> acknowledgeAlert(String id, {String? heartWarriorId}) async {
    final path = heartWarriorId != null
        ? '/emergency/alerts/$id/status?heart_warrior_id=$heartWarriorId'
        : '/emergency/alerts/$id/status';
    await _api.put(path, {'status': 'acknowledged'});
    await fetchAlerts(heartWarriorId: heartWarriorId);
  }

  bool get hasActiveRedAlert =>
      _alerts.any((a) => a.isRedAlert && a.status == 'active');

  @override
  void dispose() {
    _batterySub?.cancel();
    super.dispose();
  }
}
