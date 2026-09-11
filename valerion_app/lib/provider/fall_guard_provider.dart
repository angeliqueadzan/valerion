import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../config/api_config.dart';
import '../service/api_service.dart';
import '../service/fall_guard_service.dart';

/// Which sensor source is currently driving fall detection.
enum _AccelSource { native, fallback }

/// FallGuard controller.
///
/// Fall thresholds match AGENTS.md <fallguard>:
///   - impact:   M >= 2.5 G   (M = sqrt(ax^2+ay^2+az^2) in G)
///   - stillness: M <  0.3 G  sustained for 10 s -> probable fall
///   - then: 15 s countdown with a CANCEL button; on unacknowledged expiry the
///     UI (via [onCountdownExpired]) sends the Red Alert SOS, which writes
///     fall_events server-side.
///
/// Sensor input comes from the native Android Foreground Service
/// (FallGuardService.kt) over the `valerion/sensor_events` EventChannel.
/// `sensors_plus` is a foreground-only fallback, engaged when that stream
/// errors or goes silent (one-way; re-primes to native on the next [start]).
///
/// Rise Safely Alert (lying-to-standing detection) is intentionally NOT
/// implemented — it was cut from scope (AGENTS.md <forbidden-features>).
class FallGuardProvider extends ChangeNotifier {
  static const double impactThresholdG = 2.5;
  static const double stillnessThresholdG = 0.3;
  static const Duration stillnessDuration = Duration(seconds: 10);
  static const int countdownSeconds = 15;

  static const double _g = 9.80665;

  // Watchdog tuning. 4s stale window >> the native worst-case ~200ms night
  // cadence; 8s boot grace covers Android foreground-service start latency.
  static const Duration _watchdogPeriod = Duration(seconds: 3);
  static const Duration _nativeStaleAfter = Duration(seconds: 4);
  static const Duration _nativeBootGrace = Duration(seconds: 8);

  final ApiService _api = ApiService();
  final FallGuardService _native = FallGuardService();

  StreamSubscription<SensorSample>? _nativeSub;
  StreamSubscription<AccelerometerEvent>? _accelSub; // fallback only
  Timer? _watchdog;
  Timer? _stillnessTimer;
  Timer? _countdownTimer;

  bool _monitoring = false;
  bool _impactSeen = false;
  bool _fallSuspected = false;
  int _countdown = countdownSeconds;
  DateTime? _suspectedAt;

  _AccelSource _activeSource = _AccelSource.native;
  DateTime? _startedAt;
  DateTime? _lastNativeSampleAt;

  // Latest gyroscope reading (rad/s), forwarded from native. Exposed for future
  // work only — nothing in the evaluated detection algorithm consumes it
  // (see [enableGyroGate]).
  double _gyroX = 0, _gyroY = 0, _gyroZ = 0;
  DateTime? _lastRotationRateAt;

  /// Fired once when the 15 s countdown reaches 0 without the HW acknowledging.
  /// The home screen sets this to auto-send the Red Alert SOS.
  Future<void> Function()? onCountdownExpired;
  bool _sosDispatched = false;

  bool get monitoring => _monitoring;
  bool get fallSuspected => _fallSuspected;
  int get countdown => _countdown;

  double get gyroX => _gyroX;
  double get gyroY => _gyroY;
  double get gyroZ => _gyroZ;

  /// Latest angular velocity (rad/s), or null if none seen yet. Exposed for
  /// future work; NOT used by the evaluated fall-detection algorithm.
  ({double x, double y, double z})? get latestRotationRate =>
      _lastRotationRateAt == null ? null : (x: _gyroX, y: _gyroY, z: _gyroZ);

  /// THESIS-PROPOSAL CHANGE REQUIRED BEFORE ENABLING. The approved design
  /// (CLAUDE.md <fallguard>) is accelerometer-only; "gyroscope" appears in no
  /// Bab 1 (Batasan Masalah) / Bab 3 (Metodologi) text. Flipping this changes
  /// the evaluated algorithm and is out of the current scope.
  bool enableGyroGate = false;

  /// Never reached while [enableGyroGate] is false (short-circuited by `&&`).
  /// Returns true so that enabling the flag without a real implementation is
  /// behaviourally identical to the flag being off.
  bool _gyroConfirmsImpact() => true;

  /// Starts the native Foreground Service and begins consuming its sensor
  /// stream. Falls back to `sensors_plus` if the native stream never delivers.
  Future<void> start({required String authToken}) async {
    if (_monitoring) return;
    _monitoring = true;
    _startedAt = DateTime.now();
    _activeSource = _AccelSource.native;
    _lastNativeSampleAt = null;
    notifyListeners();

    try {
      await _native.startService(
          authToken: authToken, baseUrl: ApiConfig.origin);
    } catch (_) {
      // Native service unavailable (e.g. no plugin on this build) — the
      // watchdog demotes to the sensors_plus fallback shortly.
    }

    _subscribeNative();
    _watchdog = Timer.periodic(_watchdogPeriod, (_) => _tickWatchdog());
  }

  void _subscribeNative() {
    _nativeSub?.cancel();
    _nativeSub = _native.sensorSamples().listen(
          _onNativeSample,
          onError: (_) => _demoteToFallback(),
          onDone: _demoteToFallback,
          cancelOnError: false,
        );
  }

  void _onNativeSample(SensorSample s) {
    _lastNativeSampleAt = DateTime.now(); // accel OR gyro proves liveness
    switch (s.kind) {
      case SensorKind.accelerometer:
        _processAccelSample(_AccelSource.native, s.x, s.y, s.z);
        break;
      case SensorKind.gyroscope:
        _gyroX = s.x;
        _gyroY = s.y;
        _gyroZ = s.z;
        _lastRotationRateAt = _lastNativeSampleAt;
        // No notifyListeners(): gyro can arrive at up to 50 Hz and nothing in
        // the UI renders it live.
        break;
    }
  }

  void _tickWatchdog() {
    if (!_monitoring || _activeSource == _AccelSource.fallback) return;
    final now = DateTime.now();
    if (now.difference(_startedAt ?? now) <= _nativeBootGrace) return;
    final last = _lastNativeSampleAt;
    if (last == null || now.difference(last) > _nativeStaleAfter) {
      _demoteToFallback();
    }
  }

  /// One-way switch to the `sensors_plus` foreground fallback. Re-primes to
  /// native only on the next [start].
  void _demoteToFallback() {
    if (_activeSource == _AccelSource.fallback) return;
    _activeSource = _AccelSource.fallback;
    _accelSub ??= accelerometerEventStream().listen(_onAccel);
    _resetImpact(); // don't let a half-observed window finish across a switch
    // _nativeSub stays open so gyro data still flows if the service recovers.
  }

  Future<void> stop() async {
    _monitoring = false;
    _watchdog?.cancel();
    _watchdog = null;
    await _nativeSub?.cancel();
    _nativeSub = null;
    await _accelSub?.cancel();
    _accelSub = null;
    _stillnessTimer?.cancel();
    _countdownTimer?.cancel();
    _impactSeen = false;
    _fallSuspected = false;
    _sosDispatched = false;
    _lastNativeSampleAt = null;
    try {
      await _native.stopService();
    } catch (_) {}
    notifyListeners();
  }

  /// `sensors_plus` adapter (fallback path).
  void _onAccel(AccelerometerEvent e) =>
      _processAccelSample(_AccelSource.fallback, e.x, e.y, e.z);

  /// Fall-detection state machine. The body is the previous `_onAccel` body
  /// unchanged — only the [src] parameter, the source guard, and the (inert)
  /// gyro-gate line are new. The formula and the 2.5G / 0.3G / 10s constants
  /// are fixed by CLAUDE.md <fallguard> (thesis proposal, Bab 3); do not
  /// change them.
  void _processAccelSample(_AccelSource src, double x, double y, double z) {
    if (src != _activeSource) return; // exactly one source drives detection

    final magnitudeG = math.sqrt(x * x + y * y + z * z) / _g;

    if (!_impactSeen && magnitudeG >= impactThresholdG) {
      if (enableGyroGate && !_gyroConfirmsImpact()) return; // inert while off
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
    _sosDispatched = false;
    notifyListeners();

    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      _countdown--;
      notifyListeners();
      if (_countdown <= 0) {
        t.cancel();
        _fireExpirySos();
      }
    });
  }

  /// Countdown elapsed without CANCEL or SEND-NOW. Ask the UI to dispatch the
  /// Red Alert SOS, exactly once. [_fallSuspected] stays true until the UI
  /// calls [acknowledgeSosSent].
  Future<void> _fireExpirySos() async {
    if (_sosDispatched) return;
    _sosDispatched = true;
    try {
      await onCountdownExpired?.call();
    } catch (_) {
      // A UI-side failure must not crash the monitor.
    }
  }

  /// HW pressed "SAYA BAIK-BAIK SAJA" before the countdown expired. Logs the
  /// dismissed detection for the Guardian activity feed (migration 008) and
  /// clears state. No SOS is sent.
  Future<void> cancelCountdown() async {
    _countdownTimer?.cancel();
    _sosDispatched = false;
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

  /// Called by the UI once it has dispatched the SOS for an expired (or
  /// send-now) countdown, to reset the state machine. Sets [_sosDispatched]
  /// eagerly to win the race with the timer firing on the same tick.
  void acknowledgeSosSent() {
    _sosDispatched = true;
    _countdownTimer?.cancel();
    _fallSuspected = false;
    _resetImpact();
    notifyListeners();
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    _nativeSub?.cancel();
    _accelSub?.cancel();
    _stillnessTimer?.cancel();
    _countdownTimer?.cancel();
    onCountdownExpired = null;
    super.dispose();
  }
}
