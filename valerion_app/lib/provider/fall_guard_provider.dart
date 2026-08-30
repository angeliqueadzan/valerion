import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../config/api_config.dart';
import '../service/api_service.dart';
import '../service/fall_guard_service.dart';

/// FallGuard controller.
///
/// Fall thresholds match AGENTS.md <fallguard>:
///   - impact:   M >= 2.5 G   (M = sqrt(ax^2+ay^2+az^2) in G)
///   - stillness: M <  0.3 G  sustained for 10 s -> probable fall
///   - then: 15 s countdown with a CANCEL button; on expiry the caller sends
///     the Red Alert SOS and the native service writes fall_events.
///
/// The authoritative sensor loop + background GPS live in the native
/// Foreground Service (FallGuardService.kt). This Dart monitor is the
/// foreground fallback and the owner of the shared countdown state machine
/// used by both the fall path and the manual SOS button.
///
/// Rise Safely Alert (lying-to-standing detection) is intentionally NOT
/// implemented — it was cut from scope (AGENTS.md <forbidden-features>).
class FallGuardProvider extends ChangeNotifier {
  static const double impactThresholdG = 2.5;
  static const double stillnessThresholdG = 0.3;
  static const Duration stillnessDuration = Duration(seconds: 10);
  static const int countdownSeconds = 15;

  static const double _g = 9.80665;

  final ApiService _api = ApiService();
  final FallGuardService _native = FallGuardService();

  StreamSubscription<AccelerometerEvent>? _accelSub;
  Timer? _stillnessTimer;
  Timer? _countdownTimer;

  bool _monitoring = false;
  bool _impactSeen = false;
  bool _fallSuspected = false;
  int _countdown = countdownSeconds;
  DateTime? _suspectedAt;

  bool get monitoring => _monitoring;
  bool get fallSuspected => _fallSuspected;
  int get countdown => _countdown;

  /// Starts the native Foreground Service (background sensors + GPS) and the
  /// Dart foreground fallback monitor.
  Future<void> start({required String authToken}) async {
    if (_monitoring) return;
    _monitoring = true;
    notifyListeners();

    try {
      await _native.startService(authToken: authToken, baseUrl: ApiConfig.origin);
    } catch (_) {
      // Native service unavailable (e.g. no plugin on this build) — the Dart
      // fallback below still covers the foreground case.
    }

    _accelSub = accelerometerEventStream().listen(_onAccel);
  }

  Future<void> stop() async {
    _monitoring = false;
    await _accelSub?.cancel();
    _accelSub = null;
    _stillnessTimer?.cancel();
    _countdownTimer?.cancel();
    _impactSeen = false;
    _fallSuspected = false;
    try {
      await _native.stopService();
    } catch (_) {}
    notifyListeners();
  }

  void _onAccel(AccelerometerEvent e) {
    final magnitudeG =
        math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z) / _g;

    if (!_impactSeen && magnitudeG >= impactThresholdG) {
      _impactSeen = true;
      _suspectedAt = DateTime.now();
      _stillnessTimer?.cancel();
      _stillnessTimer = Timer(stillnessDuration, () {
        // Reached the end of the observation window still "impacted": if the
        // device has been near-still since, treat it as a probable fall.
        if (_impactSeen && !_fallSuspected) _beginCountdown();
      });
      return;
    }

    if (_impactSeen && !_fallSuspected) {
      // Movement above the stillness floor during the window cancels the
      // suspicion — the person is clearly moving.
      final movingG = (magnitudeG - 1.0).abs(); // subtract gravity baseline
      if (movingG > stillnessThresholdG &&
          DateTime.now().difference(_suspectedAt ?? DateTime.now()) <
              stillnessDuration) {
        _resetImpact();
      }
    }
  }

  void _resetImpact() {
    _impactSeen = false;
    _suspectedAt = null;
    _stillnessTimer?.cancel();
  }

  void _beginCountdown() {
    _fallSuspected = true;
    _countdown = countdownSeconds;
    notifyListeners();

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      _countdown--;
      notifyListeners();
      if (_countdown <= 0) {
        t.cancel();
        // Caller (home screen) observes fallSuspected + countdown == 0 and
        // fires the Red Alert SOS via EmergencyProvider.
      }
    });
  }

  /// HW pressed "SAYA BAIK-BAIK SAJA" before the countdown expired. Logs the
  /// dismissed detection for the Guardian activity feed (migration 008) and
  /// clears state. No SOS is sent.
  Future<void> cancelCountdown() async {
    _countdownTimer?.cancel();
    final detectedAt = _suspectedAt ?? DateTime.now();
    _fallSuspected = false;
    _resetImpact();
    notifyListeners();

    try {
      await _api.post('/emergency/fall-cancelled', {
        'detected_at': detectedAt.toUtc().toIso8601String(),
      });
    } catch (_) {
      // Best-effort — a failed log must not disrupt the app.
    }
  }

  /// Called by the caller once it has dispatched the SOS for an expired
  /// countdown, to reset the state machine.
  void acknowledgeSosSent() {
    _countdownTimer?.cancel();
    _fallSuspected = false;
    _resetImpact();
    notifyListeners();
  }

  @override
  void dispose() {
    _accelSub?.cancel();
    _stillnessTimer?.cancel();
    _countdownTimer?.cancel();
    super.dispose();
  }
}
