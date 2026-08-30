import 'package:flutter/services.dart';

/// Dart side of the `valerion/fall_guard` MethodChannel implemented in
/// android/app/src/main/kotlin/.../MainActivity.kt (recovered — do not edit).
///
/// The native Android Foreground Service (FallGuardService.kt) owns the sensor
/// loop and background GPS polling; this class only starts/stops it and passes
/// down the JWT + API origin it needs to post location updates while the app is
/// backgrounded.
class FallGuardService {
  static const MethodChannel _channel = MethodChannel('valerion/fall_guard');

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
}
