import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../model/emergency.dart';
import '../service/api_service.dart';
import '../service/battery_service.dart';

class EmergencyProvider extends ChangeNotifier {
  static const _kPendingSos = 'valerion.emergency.pending_sos';

  // Injectable for tests (provider tests feed a MockClient); production uses
  // the shared default instance.
  final ApiService _api;
  EmergencyProvider({ApiService? api}) : _api = api ?? ApiService();
  final BatteryService _batteryService = BatteryService();

  List<EmergencyAlert> _alerts = [];
  bool _loading = false;
  String? _error;
  int _batteryLevel = 0;

  /// SOS payloads that never reached the server (device offline on the
  /// DARURAT path). Persisted so a killed app still offers resend on next
  /// launch. Never auto-sent: the HW confirms via UI — a surprise SOS to
  /// the Guardian is worse than a delayed one the HW explicitly approves.
  List<Map<String, dynamic>> _pendingSos = [];

  List<Map<String, dynamic>> get pendingSos =>
      List.unmodifiable(_pendingSos);
  bool get hasPendingSos => _pendingSos.isNotEmpty;

  StreamSubscription<int>? _batterySub;

  List<EmergencyAlert> get alerts => _alerts;
  bool get loading => _loading;
  String? get error => _error;
  int get batteryLevel => _batteryLevel;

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

  /// 5e/S-4: a 128-bit random hex id, generated ONCE per logical alert and
  /// reused across every retry and the offline queue. The backend's partial
  /// unique index (heart_warrior_id, client_event_id) absorbs the retry, so
  /// a timeout-then-retry cannot double-alert the Guardian. Random.secure +
  /// a timestamp salt is enough for one opaque token — no new dependency.
  String _newClientEventId() {
    final r = Random.secure();
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final hex =
        List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return 'evt-$ts-$hex';
  }

  /// Starts periodic battery polling so the latest level is available for the
  /// SOS payload. Low-battery Guardian notifications are raised server-side
  /// from `hw_locations` (`PATCH /heart-warrior/location`), never here: the
  /// client has no endpoint to post them and a per-poll counter would spam the
  /// inbox.
  Future<void> startBatteryMonitoring() async {
    if (_batterySub != null) return;
    await refreshBatteryLevel();

    _batterySub = _batteryService.batteryStream.listen((level) {
      _batteryLevel = level;
      notifyListeners();
    });
  }

  /// Sends the Red Alert SOS. Retries once after a short delay on failure
  /// (transient network on the DARURAT path) and reports whether the alert
  /// was actually recorded server-side. Callers MUST surface `false` to the
  /// HW — a silent failure on this path is unacceptable.
  ///
  /// [source] must be one of `sos_manual`, `sos_auto_voice`, `fall_detected`
  /// (see backend SOSRequest). A fall-sourced SOS is what makes the backend
  /// write the `fall_events` row, so never default it away at call sites.
  ///
  /// [lat]/[lng] are nullable: when the caller has no GPS fix, pass null —
  /// the backend now accepts a GPS-less SOS rather than storing a (0,0)
  /// placeholder that would misrepresent the patient's position (see
  /// reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md, item B3).
  /// Never substitute 0.0 here for "no fix".
  Future<bool> triggerSOS(double? lat, double? lng,
      {double? accuracy, String source = 'sos_manual'}) async {
    _loading = true;
    _error = null;
    notifyListeners();

    await refreshBatteryLevel();

    // 5e/S-4: ONE id per logical alert — the same value rides every retry
    // attempt and the offline-queue payload, so the backend's
    // (heart_warrior_id, client_event_id) dedupe absorbs the retry instead of
    // double-alerting the Guardian.
    final clientEventId = _newClientEventId();

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _api.post('/emergency/sos', {
          'latitude': lat,
          'longitude': lng,
          'accuracy_meters': accuracy,
          'battery_level': _batteryLevel,
          // No patient_name: the backend derives identity from the JWT and
          // fills the display name from the HW profile (emergency_service.go
          // TriggerSOS). The client-side field was dead code - setPatientName
          // had zero callers - and identity rests on the session JWT (item 7b).
          'client_event_id': clientEventId,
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
        await _enqueuePendingSos({
          'latitude': lat,
          'longitude': lng,
          'accuracy_meters': accuracy,
          'battery_level': _batteryLevel,
          'client_event_id': clientEventId,
          'source': source,
          'queued_at': DateTime.now().toUtc().toIso8601String(),
        });
      }
    }

    _loading = false;
    notifyListeners();
    return false;
  }

  Future<void> _enqueuePendingSos(Map<String, dynamic> payload) async {
    // Dedupe first: a retry of the same failed send (same lat/lng/source)
    // replaces its earlier queued copy instead of piling up as a second
    // entry. Without this, FIFO-evicting below on >5 could drop a
    // genuinely distinct emergency instead of the actual duplicate (F5,
    // reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md).
    _pendingSos.removeWhere((p) =>
        p['latitude'] == payload['latitude'] &&
        p['longitude'] == payload['longitude'] &&
        p['source'] == payload['source']);
    _pendingSos.add(payload);
    // Cap the queue: beyond 5 unsent SOS *after* dedupe, the oldest are
    // dropped to keep the most recent distinct emergencies.
    while (_pendingSos.length > 5) {
      _pendingSos.removeAt(0);
    }
    await _persistPendingSos();
    notifyListeners();
  }

  Future<void> _persistPendingSos() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPendingSos, jsonEncode(_pendingSos));
  }

  /// Loads the persisted unsent-SOS queue (call on app start).
  Future<void> loadPendingSos() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kPendingSos);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        _pendingSos = decoded
            .whereType<Map<String, dynamic>>()
            .toList();
        notifyListeners();
      }
    } catch (_) {
      // Corrupt queue must never block startup; it gets overwritten on the
      // next enqueue.
    }
  }

  bool _flushingPendingSos = false;
  bool get flushingPendingSos => _flushingPendingSos;

  /// Attempts to send every queued SOS. Drops successes, keeps failures.
  /// Returns true only when the queue is fully drained.
  ///
  /// Guarded against re-entrancy: without [_flushingPendingSos], a
  /// double-tap on the "KIRIM" button could run two overlapping flushes
  /// over the same (not-yet-cleared) _pendingSos list, double-posting the
  /// same queued SOS (F4, reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md).
  Future<bool> flushPendingSos() async {
    if (_flushingPendingSos) return false;
    _flushingPendingSos = true;
    notifyListeners();
    try {
      final remaining = <Map<String, dynamic>>[];
      for (final payload in _pendingSos) {
        try {
          await _api.post('/emergency/sos', {
            'latitude': payload['latitude'],
            'longitude': payload['longitude'],
            'accuracy_meters': payload['accuracy_meters'],
            'battery_level': payload['battery_level'] ?? 0,
            // 5e/S-4: forward the ORIGINAL id so a late flush cannot
            // duplicate an alert whose first attempt actually landed.
            // Legacy payloads without the key flush without dedupe.
            'client_event_id': payload['client_event_id'] ?? '',
            // Legacy queued payloads may still carry patient_name; it is
            // deliberately not forwarded - identity is JWT-derived and the
            // display name comes from the HW profile server-side (item 7b).
            'source': payload['source'] ?? 'sos_manual',
          });
        } catch (_) {
          remaining.add(payload);
        }
      }
      _pendingSos = remaining;
      await _persistPendingSos();
      return remaining.isEmpty;
    } finally {
      _flushingPendingSos = false;
      notifyListeners();
    }
  }

  /// Discards the queue (HW explicitly cancels; logout cleanup, S-12).
  /// Removes the key outright instead of persisting `'[]'`: the persisted
  /// copy is what survives into the next session on this device, and an
  /// empty list has nothing worth persisting. Logged nowhere — a discarded
  /// unsent SOS is indistinguishable from never pressed.
  Future<void> clearPendingSos() async {
    _pendingSos = [];
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kPendingSos);
    notifyListeners();
  }

  /// [lat]/[lng] nullable — same "never substitute 0.0 for no fix" rule as
  /// [triggerSOS]. Returns whether it actually reached the backend — the
  /// caller (HW confirmation flow) must be able to tell the HW it failed,
  /// same reasoning as [triggerSOS]'s own doc comment.
  Future<bool> triggerYellowAlert(double? lat, double? lng, {
    String triggerSource = 'button',
    String? symptoms,
  }) async {
    _loading = true;
    notifyListeners();

    var delivered = true;
    try {
      await _api.post('/emergency/yellow-alert', {
        'latitude': lat,
        'longitude': lng,
        'trigger_source': triggerSource,
        'symptoms': symptoms,
        // 5e/S-4: one id per logical Yellow Alert (a UI-level retry is a new
        // call and gets a new id — same contract as the SOS path).
        'client_event_id': _newClientEventId(),
      });
    } catch (e) {
      _error = e.toString();
      delivered = false;
    }

    _loading = false;
    notifyListeners();
    return delivered;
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
