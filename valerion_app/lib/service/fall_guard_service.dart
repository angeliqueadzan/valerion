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
/// - `valerion/fall_guard` MethodChannel: lifecycle control (start/stop),
///   implemented in MainActivity.kt (recovered — do not edit).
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

  /// Raw sensor readings from the native Foreground Service. Emits only while
  /// the Android service is running. Errors (e.g. `MissingPluginException` on a
  /// non-Android build, or a codec failure) propagate so the caller can fall
  /// back to a Dart-side sensor source.
  Stream<SensorSample> sensorSamples() =>
      _sensorEvents.receiveBroadcastStream().map(SensorSample.fromChannel);
}
