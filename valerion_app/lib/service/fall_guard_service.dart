import 'package:flutter/services.dart';

/// Which sensor a [SensorSample] came from.
enum SensorKind { accelerometer, gyroscope }

/// One raw reading off the native `valerion/sensor_events` EventChannel.
///
/// The native side (FallGuardService.kt) also puts a `magnitude` key on
/// accelerometer events — the resultant in G (same formula as
/// fall_detector.dart). Consumers still recompute magnitude from [x]/[y]/[z]
/// as the canonical source; the channel key is informational.
class SensorSample {
  final SensorKind kind;
  final int timestampMs;

  /// Accelerometer: m/s², gravity-inclusive, device frame.
  /// Gyroscope: rad/s, device frame.
  final double x;
  final double y;
  final double z;

  const SensorSample({
    required this.kind,
    required this.timestampMs,
    required this.x,
    required this.y,
    required this.z,
  });

  factory SensorSample.fromChannel(dynamic event) {
    final map = event as Map;
    double toD(Object? v) => (v as num).toDouble();
    final type = map['type'] as String?;
    return SensorSample(
      kind:
          type == 'gyroscope' ? SensorKind.gyroscope : SensorKind.accelerometer,
      timestampMs: (map['timestamp'] as num?)?.toInt() ?? 0,
      x: toD(map['x']),
      y: toD(map['y']),
      z: toD(map['z']),
    );
  }
}

/// Dart side of the FallGuard native bridge.
///
/// - `valerion/fall_guard` MethodChannel: lifecycle control (start/stop) plus
///   credential persistence for the SOS Widget/lock-screen action (FR-06),
///   implemented in MainActivity.kt.
/// - `valerion/sensor_events` EventChannel: the raw accelerometer + gyroscope
///   stream from the native Android Foreground Service (FallGuardService.kt).
///   Only emits while that service is running.
///
/// TODO(iOS future work): port the native side with CoreMotion
/// (CMAccelerometer + CMGyro) and BGProcessingTask/BGAppRefresh for
/// background delivery; reuse the threshold math from
/// fall_detection/fall_detector.dart via a Swift port so the evaluated
/// algorithm stays identical across platforms.
class FallGuardService {
  static const MethodChannel _channel = MethodChannel('valerion/fall_guard');
  static const EventChannel _sensorEvents =
      EventChannel('valerion/sensor_events');

  Future<bool> startService({
    required String authToken,
    required String baseUrl,
  }) async {
    final ok = await _channel.invokeMethod<bool>('startService', {
      'authToken': authToken,
      'baseUrl': baseUrl,
    });
    return ok ?? false;
  }

  Future<bool> stopService() async {
    final ok = await _channel.invokeMethod<bool>('stopService');
    return ok ?? false;
  }

  Future<bool> isServiceRunning() async {
    final running = await _channel.invokeMethod<bool>('isServiceRunning');
    return running ?? false;
  }

  /// Persists the JWT + API base URL to the native encrypted store
  /// independent of FallGuard's own lifecycle (FR-06 SOS Widget needs to
  /// authenticate even when FallGuard monitoring is off — previously
  /// credentials were only written as a side effect of [startService]).
  /// Call once per login/token refresh, not tied to FallGuard start/stop.
  Future<void> persistCredentials({
    required String authToken,
    required String baseUrl,
  }) async {
    try {
      await _channel.invokeMethod('persistCredentials', {
        'authToken': authToken,
        'baseUrl': baseUrl,
      });
    } catch (_) {
      // Best-effort: a failed persist must not block login. FallGuard's own
      // startService() still writes these too, as a second chance.
    }
  }

  /// Posts the native full-screen-intent notification that wakes the screen
  /// and shows MainActivity over the lock screen — call when a fall is
  /// suspected (FallGuardProvider._beginCountdown), otherwise the countdown
  /// overlay is invisible (and uncancellable) whenever the screen is off.
  /// Best-effort: a failed native call must not crash the Dart state
  /// machine, it just means the overlay stays in-app-only this time.
  Future<void> showFallAlert() async {
    try {
      await _channel.invokeMethod('showFallAlert');
    } catch (_) {}
  }

  /// Cancels the fall-alert notification and resets MainActivity's
  /// showWhenLocked/turnScreenOn flags. Call on cancel, acknowledge, or stop.
  Future<void> dismissFallAlert() async {
    try {
      await _channel.invokeMethod('dismissFallAlert');
    } catch (_) {}
  }

  /// D9: if the native fallback detector caught a fall while the Flutter
  /// process was dead and its countdown is still running, take it over. The
  /// native side stops (without sending an SOS) and Dart runs the remaining
  /// seconds, so exactly one side ever dispatches. Null when nothing to adopt.
  Future<({int remainingSeconds, DateTime detectedAt})?> adoptNativeFall() async {
    try {
      final m = await _channel.invokeMapMethod<String, dynamic>('adoptNativeFall');
      if (m == null) return null;
      return (
        remainingSeconds: (m['remainingSeconds'] as num).toInt(),
        detectedAt: DateTime.fromMillisecondsSinceEpoch(
            (m['detectedAtMs'] as num).toInt()),
      );
    } catch (_) {
      return null;
    }
  }

  /// True when the OS will honour `setFullScreenIntent` (Android 14+ requires
  /// the user to grant "Full-screen notifications" for non-calling apps).
  /// Without it the fall alert is demoted to a heads-up notification and the
  /// screen stays off. Fails open on non-Android platforms.
  Future<bool> canUseFullScreenIntent() async {
    try {
      return await _channel.invokeMethod<bool>('canUseFullScreenIntent') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Opens the OS screen where the user grants full-screen notifications.
  Future<void> openFullScreenIntentSettings() async {
    try {
      await _channel.invokeMethod('openFullScreenIntentSettings');
    } catch (_) {}
  }

  /// Raw sensor readings from the native Foreground Service. Emits only while
  /// the Android service is running. Errors (e.g. `MissingPluginException` on a
  /// non-Android build, or a codec failure) propagate so the caller can fall
  /// back to a Dart-side sensor source.
  Stream<SensorSample> sensorSamples() =>
      _sensorEvents.receiveBroadcastStream().map(SensorSample.fromChannel);
}
