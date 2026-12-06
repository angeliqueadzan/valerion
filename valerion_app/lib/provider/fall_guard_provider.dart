import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../fall_detection/fall_detector.dart' as fd;
import '../service/api_service.dart';
import '../service/fall_alarm_service.dart';
import '../service/fall_guard_service.dart';

/// Which sensor source is currently driving fall detection.
enum _AccelSource { native, fallback }

/// FallGuard controller.
///
/// Fall thresholds match AGENTS.md <fallguard> and Bab 3 (thesis-locked
/// defaults — see fall_detection/fall_detector.dart):
///   - impact:   M >= 2.5 G        (M = sqrt(ax^2+ay^2+az^2) in G)
///   - stillness: |M-1| <= 0.3 G sustained for 10 s -> probable fall
///   - gyro gate (Bab 4): angular velocity >= 1.5 rad/s at impact
///   - then: 15 s countdown with a CANCEL button; on unacknowledged expiry the
///     provider calls [sendSos], which sends the Red Alert SOS and writes
///     fall_events server-side.
///
/// Sensor input comes from the native Android Foreground Service
/// (FallGuardService.kt) over the `valerion/sensor_events` EventChannel.
/// `sensors_plus` is a foreground-only fallback, engaged when that stream
/// errors or goes silent (one-way; re-primes to native on the next [start]).
///
/// TODO(iOS future work): feed this same state machine from a CoreMotion
/// bridge (bg task delivering accel+gyro samples in the [SensorSample]
/// shape); no threshold change needed — math lives in fall_detector.dart.
///
/// Rise Safely Alert (lying-to-standing detection) is intentionally NOT
/// implemented — it was cut from scope (AGENTS.md <forbidden-features>).
class FallGuardProvider extends ChangeNotifier {
  /// Thesis-locked defaults — keep in sync with fall_detector.dart; the
  /// constructor parameter exists only for Bab 4 threshold sweeps.
  static const double impactThresholdG = fd.defaultImpactThresholdG;
  static const double stillnessThresholdG = fd.defaultStillnessThresholdG;
  static const Duration stillnessDuration = Duration(seconds: 10);
  static const int countdownSeconds = 15;

  /// Grace window right after impact where post-impact bounce/vibration is
  /// NOT treated as "the person is moving" — see rationale at its call site
  /// in [_processAccelSample]. Not a thesis-locked value; tune freely if
  /// field data (T7/T7b) shows it's too short or too long.
  static const Duration _postImpactSettleGrace = Duration(milliseconds: 800);

  /// Gyro-gate threshold (rad/s) at the impact moment. Named constant so
  /// Bab 4 can sweep it; default 1.5 per gelombang-1 decision.
  static const double gyroConfirmThresholdRadPerSec =
      fd.defaultGyroConfirmThresholdRadPerSec;

  /// [impactThreshold] defaults to the locked 2.5 G. Override ONLY for
  /// Bab 4 evaluation sweeps (e.g. 2.0/2.5/3.0 G) — never in production.
  FallGuardProvider({double impactThreshold = fd.defaultImpactThresholdG})
      : _impactThresholdG = impactThreshold {
    // Buttons on the native alert screen shown outside the app.
    FallGuardService.setNativeAlertHandlers(
      onCancel: cancelCountdown,
      onSendNow: sendNow,
    );
  }

  final double _impactThresholdG;

  // Watchdog tuning. 4s stale window >> the native 20 ms cadence (fixed
  // 50 Hz, D2); 8s boot grace covers Android foreground-service start latency.
  static const Duration _watchdogPeriod = Duration(seconds: 3);
  static const Duration _nativeStaleAfter = Duration(seconds: 4);
  static const Duration _nativeBootGrace = Duration(seconds: 8);

  final ApiService _api = ApiService();
  final FallGuardService _native = FallGuardService();

  StreamSubscription<SensorSample>? _nativeSub;
  StreamSubscription<AccelerometerEvent>? _accelSub; // fallback only
  StreamSubscription<GyroscopeEvent>? _gyroSub; // fallback gyro, parallel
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

  // Latest gyroscope reading (rad/s), forwarded from native or the
  // sensors_plus fallback. Consumed by the gyro gate at the impact moment
  // (see [enableGyroGate]); also exposed for debugging/future work.
  double _gyroX = 0, _gyroY = 0, _gyroZ = 0;
  DateTime? _lastRotationRateAt;

  /// Sends the Red Alert SOS. Injected once at app start (main.dart) because
  /// the countdown can expire while no screen is mounted — the global overlay
  /// and this provider outlive any single route.
  Future<bool> Function()? sendSos;

  /// Starts the GPS acquisition when a countdown begins, so the 15 s countdown
  /// doubles as the fix window and [sendSos] does not spend the NFR-02 budget
  /// waiting for one. Fire-and-forget; injected at app start next to [sendSos].
  void Function()? startSosPrefetch;
  bool _sosDispatched = false;

  bool get monitoring => _monitoring;
  bool get fallSuspected => _fallSuspected;
  int get countdown => _countdown;

  /// True once an expired (or send-now) countdown has started dispatching
  /// the Red Alert SOS. [cancelCountdown] checks this to avoid the race
  /// described in reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md
  /// (F2): the UI must disable/hide the cancel button once this flips true,
  /// since the SOS can no longer actually be stopped.
  bool get sosDispatched => _sosDispatched;

  double get gyroX => _gyroX;
  double get gyroY => _gyroY;
  double get gyroZ => _gyroZ;

  /// Latest angular velocity (rad/s), or null if none seen yet.
  ({double x, double y, double z})? get latestRotationRate =>
      _lastRotationRateAt == null ? null : (x: _gyroX, y: _gyroY, z: _gyroZ);

  /// Gyro gate is ACTIVE (gelombang 1): the impact branch below requires
  /// significant rotation at the impact moment. Null gyro (no sample yet)
  /// fails open → accel-only behaviour preserved.
  ///
  /// THESIS TODO (manual, non-code): naskah Bab 1 (Batasan Masalah) dan
  /// Bab 3 (Metodologi) perlu diupdate menyebut fusi accelerometer +
  /// gyroscope — desain yang disetujui sebelumnya accelerometer-only.
  bool enableGyroGate = true;

  /// Free-fall pre-phase gate (fall_detector.dart [fd.FreeFallTracker]):
  /// OFF by default so the Bab 3 baseline is what runs unless the HW turns
  /// it on. Persisted under [freeFallGatePrefKey]; the native fallback
  /// detector reads the same key (FallGuardService.isFreeFallGateOn).
  bool enableFreeFallGate = false;
  static const freeFallGatePrefKey = 'valerion.fallGuard.freeFallGate';
  final fd.FreeFallTracker _freeFall = fd.FreeFallTracker();

  /// Turns the free-fall gate on/off and persists it for the next session
  /// and for the native detector.
  Future<void> setFreeFallGate(bool on) async {
    enableFreeFallGate = on;
    _freeFall.reset();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(freeFallGatePrefKey, on);
    _logSessionParameters();
  }

  /// Reads the persisted setting (start() and the settings screen).
  Future<void> loadFreeFallGate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      enableFreeFallGate = prefs.getBool(freeFallGatePrefKey) ?? false;
    } catch (_) {
      enableFreeFallGate = false; // unknown: baseline
    }
    notifyListeners();
  }

  /// Angular-velocity gate at the impact moment. Delegates to the shared
  /// pure function so app and Bab 4 harness evaluate identical math.
  bool _gyroConfirmsImpact() {
    if (_lastRotationRateAt == null) return true; // fail open: no gyro yet
    return fd.gyroConfirmsImpact(_gyroX, _gyroY, _gyroZ,
        threshold: gyroConfirmThresholdRadPerSec);
  }

  /// Starts the native Foreground Service and begins consuming its sensor
  /// stream. Falls back to `sensors_plus` if the native stream never delivers.
  Future<void> start({required String authToken}) async {
    if (_monitoring) return;
    _monitoring = true;
    _startedAt = DateTime.now();
    _activeSource = _AccelSource.native;
    _lastNativeSampleAt = null;
    _freeFall.reset();
    await loadFreeFallGate();
    notifyListeners();

    try {
      await _native.startService(
          authToken: authToken, baseUrl: ApiConfig.origin);
    } catch (_) {
      // Native service unavailable (e.g. no plugin on this build) — the
      // watchdog demotes to the sensors_plus fallback shortly.
    }

    _subscribeNative();
    _logSessionParameters();
    _watchdog = Timer.periodic(_watchdogPeriod, (_) => _tickWatchdog());
    unawaited(_adoptNativeFallIfAny());
  }

  /// One line per monitoring session (and per source switch) with every
  /// parameter the Dart detector runs under, so a Bab 4 trial can be tied to
  /// its exact configuration. Values come from the fields actually used
  /// below, never retyped. No patient data.
  void _logSessionParameters() {
    debugPrint('[FallGuard] detector=dart source=${_activeSource.name}'
        ' sampling=${fd.defaultSamplingHz}Hz'
        ' impact=${_impactThresholdG}G'
        ' stillness=${stillnessThresholdG}G/${stillnessDuration.inSeconds}s'
        ' gyro=${gyroConfirmThresholdRadPerSec}rad/s gyroGate=$enableGyroGate'
        ' settle=${_postImpactSettleGrace.inMilliseconds}ms'
        ' freeFallGate=$enableFreeFallGate'
        '(<=${_freeFall.thresholdG}G>=${_freeFall.minDurationMs}ms'
        ' within ${_freeFall.lookbackMs}ms)'
        ' countdown=${countdownSeconds}s');
  }

  /// D9: the native service may have detected a fall while this process was
  /// dead and still be counting down. Take over so the overlay + cancel button
  /// appear; native stops without sending, so no duplicate SOS.
  Future<void> _adoptNativeFallIfAny() async {
    final adopted = await _native.adoptNativeFall();
    if (adopted == null || !_monitoring || _fallSuspected) return;
    _suspectedAt = adopted.detectedAt;
    _beginCountdown(seconds: adopted.remainingSeconds);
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
        _processAccelSample(_AccelSource.native, s.x, s.y, s.z,
            tMs: s.timestampMs > 0
                ? s.timestampMs
                : DateTime.now().millisecondsSinceEpoch);
        break;
      case SensorKind.gyroscope:
        _processGyroSample(
            _AccelSource.native, s.x, s.y, s.z, _lastNativeSampleAt!);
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
    debugPrint('[FallGuard DEBUG] demoted native -> sensors_plus fallback '
        '(native stream errored/went silent)');
    _activeSource = _AccelSource.fallback;
    // Explicit 50 Hz (D2): sensors_plus defaults to 200 ms = 5 Hz, which
    // would silently reintroduce the low-rate path D2 removed from native.
    _accelSub ??=
        accelerometerEventStream(samplingPeriod: fd.defaultSamplingPeriod)
            .listen(_onAccel);
    _gyroSub ??= gyroscopeEventStream(samplingPeriod: fd.defaultSamplingPeriod)
        .listen(_onGyro);
    _logSessionParameters();
    _resetImpact(); // don't let a half-observed window finish across a switch
    // _nativeSub stays open (native gyro samples may still arrive), but
    // _processGyroSample's source guard below drops them while fallback is
    // active — only one source may ever write _gyroX/Y/Z, same invariant as
    // accel. Without that guard, native and sensors_plus gyro events would
    // interleave into the same fields and corrupt the gyro gate's reading at
    // the impact moment (F3, reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md).
  }

  Future<void> stop() async {
    _monitoring = false;
    _watchdog?.cancel();
    _watchdog = null;
    await _nativeSub?.cancel();
    _nativeSub = null;
    await _accelSub?.cancel();
    _accelSub = null;
    await _gyroSub?.cancel();
    _gyroSub = null;
    _stillnessTimer?.cancel();
    _countdownTimer?.cancel();
    _impactSeen = false;
    _fallSuspected = false;
    _sosDispatched = false;
    _lastNativeSampleAt = null;
    unawaited(FallAlarmService.stop());
    try {
      await _native.stopService();
    } catch (_) {}
    unawaited(_native.dismissFallAlert());
    notifyListeners();
  }

  /// `sensors_plus` adapter (fallback path): accel drives detection,
  /// gyro feeds the gate in parallel — mirroring the native stream, which
  /// carries both sensor kinds over the EventChannel.
  void _onAccel(AccelerometerEvent e) =>
      _processAccelSample(_AccelSource.fallback, e.x, e.y, e.z,
          tMs: DateTime.now().millisecondsSinceEpoch);

  void _onGyro(GyroscopeEvent e) {
    _processGyroSample(_AccelSource.fallback, e.x, e.y, e.z, DateTime.now());
  }

  /// Gyro gate input, guarded the same way as [_processAccelSample]: only
  /// the currently active source may update [_gyroX]/[_gyroY]/[_gyroZ]. Both
  /// native and sensors_plus gyro streams can be live at once after a
  /// demote (see [_demoteToFallback]), so without this guard their samples
  /// would interleave and corrupt the reading [_gyroConfirmsImpact] checks
  /// at the impact moment.
  void _processGyroSample(
      _AccelSource src, double x, double y, double z, DateTime at) {
    if (src != _activeSource) return;
    _gyroX = x;
    _gyroY = y;
    _gyroZ = z;
    _lastRotationRateAt = at;
    // No notifyListeners(): gyro can arrive at up to 50 Hz and nothing in
    // the UI renders it live.
  }

  /// Fall-detection state machine. The formula and the 2.5G / |M-1|<=0.3G /
  /// 10s defaults are fixed by CLAUDE.md <fallguard> (thesis proposal, Bab 3);
  /// sweep them only via the constructor parameter, never by editing.
  void _processAccelSample(_AccelSource src, double x, double y, double z,
      {required int tMs}) {
    if (src != _activeSource) return; // exactly one source drives detection

    final magnitudeG = fd.accelMagnitudeG(x, y, z);
    // Asked before this sample is added: an impact sample is far above the
    // free-fall threshold, so the phase must have ended before it.
    final freeFallSeen = _freeFall.confirmsImpact(tMs);
    _freeFall.add(tMs, magnitudeG);

    if (magnitudeG >= _impactThresholdG - 0.5) {
      // TEMP DIAGNOSTIC (2026-10-16): no sensor telemetry is persisted
      // anywhere, so a failed field drop test is otherwise unexplainable.
      // Remove once the trigger-miss is root-caused.
      final gyroMag = _lastRotationRateAt == null
          ? null
          : fd.gyroMagnitudeRadPerSec(_gyroX, _gyroY, _gyroZ);
      debugPrint(
          '[FallGuard DEBUG] src=$src M=${magnitudeG.toStringAsFixed(2)}G '
          'gyro=${gyroMag?.toStringAsFixed(2) ?? "null"}rad/s '
          'impactSeen=$_impactSeen gateOn=$enableGyroGate '
          'gatePass=${_gyroConfirmsImpact()}');
    }

    if (!_impactSeen && magnitudeG >= _impactThresholdG) {
      if (enableGyroGate && !_gyroConfirmsImpact())
        return; // low rotation: not a fall
      // Optional stricter rule (default OFF): no free-fall phase just before
      // the impact means the phone was set down / dropped a few cm.
      if (enableFreeFallGate && !freeFallSeen) {
        debugPrint('[FallGuard] impact rejected by free-fall gate '
            'M=${magnitudeG.toStringAsFixed(2)}G');
        return;
      }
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
      final sinceImpact =
          DateTime.now().difference(_suspectedAt ?? DateTime.now());

      // Settle grace: a real impact (floor or body) often bounces/vibrates
      // for a short moment afterward — confirmed 2026-10-16 via adb logcat
      // on a real floor drop (6-12G impact, gyro gate passed) where a single
      // post-impact sample 150-200ms later still exceeded the stillness
      // floor and cancelled the detection before the 10s window could ever
      // complete. Ignoring movement during this short window doesn't touch
      // the thesis-locked impact/stillness/duration values (Bab 3) — it
      // only delays when the stillness clock starts being enforced.
      if (sinceImpact < _postImpactSettleGrace) return;

      // Movement above the stillness floor during the window cancels the
      // suspicion — the person is clearly moving.
      final movingG = (magnitudeG - 1.0).abs(); // subtract gravity baseline
      if (movingG > stillnessThresholdG && sinceImpact < stillnessDuration) {
        _resetImpact();
      }
    }
  }

  void _resetImpact() {
    _impactSeen = false;
    _suspectedAt = null;
    _stillnessTimer?.cancel();
  }

  void _beginCountdown({int seconds = countdownSeconds}) {
    // Sensor/timer callbacks can race; a second entry would restart the alarm
    // and reset the countdown mid-flight.
    if (_fallSuspected) return;
    _fallSuspected = true;
    _countdown =
        seconds; // < countdownSeconds only when adopting a native one (D9)
    _sosDispatched = false;

    // NFR-02: the fix starts now, not when the SOS is sent. Nothing waits on
    // it here; sendSos caps its own wait at ~1 s.
    startSosPrefetch?.call();
    notifyListeners();

    // Wakes the screen / shows over the lock screen (see
    // reports-history/bugs/kritis/fallguard-overlay-tidak-muncul-layar-mati.md)
    // — without this the countdown overlay is invisible whenever the screen is
    // off, so CANCEL can never actually be tapped.
    unawaited(_native.showFallAlert(remainingSeconds: seconds));

    // Started here, not in the overlay widget: the widget is not built while
    // the app is backgrounded, but the alarm must still sound then.
    unawaited(FallAlarmService.start());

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

  /// Countdown elapsed without CANCEL. Asks the injected [sendSos] to dispatch
  /// the Red Alert SOS exactly once, then resets state. Runs even when no UI is
  /// mounted, so the alert is never lost to an unmounted route.
  Future<void> sendNow() async {
    if (_sosDispatched) return;
    _sosDispatched = true;
    // NFR-02 measurement marker (K-09): t0 = the moment the fall is
    // confirmed and the SOS starts going out. Parsed by
    // tools/nfr02_latency.dart. Device wall clock, no patient data.
    debugPrint('[NFR02] t0_sos_confirmed '
        'epoch_ms=${DateTime.now().millisecondsSinceEpoch} detector=dart');
    notifyListeners();
    try {
      await sendSos?.call();
    } finally {
      acknowledgeSosSent();
    }
  }

  Future<void> _fireExpirySos() => sendNow();

  /// HW pressed "SAYA BAIK-BAIK SAJA" before the countdown expired. Logs the
  /// dismissed detection for the Guardian activity feed (migration 008) and
  /// clears state. No SOS is sent.
  ///
  /// No-op once [sosDispatched] is already true: the expiry SOS dispatch
  /// (`_fireExpirySos`) may still be awaiting a slow GPS fix when the UI
  /// lets this fire, and there is no way to actually stop an SOS that has
  /// already started sending. Without this guard, cancelling here would
  /// reset state and log a false "cancelled" while the real SOS still lands
  /// at the Guardian moments later (F2 in the audit above).
  ///
  /// Returns false when nothing was cancelled because the SOS is already
  /// going out (the native alert screen shows that instead of closing).
  Future<bool> cancelCountdown() async {
    if (_sosDispatched) return false;
    if (!_fallSuspected) {
      // Already over (e.g. a stale native screen): just make sure it closes.
      unawaited(_native.dismissFallAlert());
      return true;
    }
    _countdownTimer?.cancel();
    final detectedAt = _suspectedAt ?? DateTime.now();
    _fallSuspected = false;
    _resetImpact();
    notifyListeners();
    unawaited(FallAlarmService.stop());
    unawaited(_native.dismissFallAlert());

    try {
      await _api.post('/emergency/fall-cancelled', {
        'detected_at': detectedAt.toUtc().toIso8601String(),
      });
    } catch (_) {
      // Best-effort — a failed log must not disrupt the app.
    }
    return true;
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
    unawaited(FallAlarmService.stop());
    unawaited(_native.dismissFallAlert());
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    _nativeSub?.cancel();
    _accelSub?.cancel();
    _gyroSub?.cancel();
    _stillnessTimer?.cancel();
    _countdownTimer?.cancel();
    sendSos = null;
    startSosPrefetch = null;
    super.dispose();
  }
}
