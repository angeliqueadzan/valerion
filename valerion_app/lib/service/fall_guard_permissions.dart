import 'package:permission_handler/permission_handler.dart';

import 'fall_guard_service.dart';

/// Snapshot of the runtime permissions FallGuard depends on.
///
/// Critical for full operation: [locationAlways] (background GPS posts from
/// the native foreground service) + [activityRecognition] (ACTIVITY_RECOGNITION,
/// the runtime prerequisite of the health foreground-service type on
/// Android 14+; BODY_SENSORS is heart-rate only and not needed for the
/// accelerometer/gyroscope). Notification/mic are supporting.
class FallGuardPermissionStatus {
  final PermissionStatus locationAlways;
  final PermissionStatus activityRecognition;
  final PermissionStatus notification;
  final PermissionStatus microphone;

  /// Android 14+ only: false when "Full-screen notifications" is not granted,
  /// so the fall alert cannot wake the screen from locked/off.
  final bool canWakeScreen;

  /// False when "Display over other apps" is not granted, so the fall alert
  /// screen cannot appear while the phone is unlocked and in use (home
  /// screen or another app) — only a notification shows there.
  final bool canShowOverApps;

  const FallGuardPermissionStatus({
    required this.locationAlways,
    required this.activityRecognition,
    required this.notification,
    required this.microphone,
    required this.canWakeScreen,
    this.canShowOverApps = true,
  });

  bool get needsOverlay => !canShowOverApps;

  /// Minimum for full FallGuard operation (background GPS + motion sensors).
  bool get fallGuardReady =>
      locationAlways.isGranted && activityRecognition.isGranted;

  /// The countdown overlay can only be cancelled if the screen actually wakes.
  bool get needsFullScreenIntent => !canWakeScreen;

  /// True when a critical permission is permanently denied, i.e. only the
  /// system Settings screen can still grant it — the UI must deep-link there
  /// instead of re-showing a system dialog that will never appear.
  bool get needsSettings =>
      (!locationAlways.isGranted && locationAlways.isPermanentlyDenied) ||
      (!activityRecognition.isGranted && activityRecognition.isPermanentlyDenied);
}

/// Reads the current permission state without showing any dialog.
Future<FallGuardPermissionStatus> checkFallGuardPermissions() async {
  return FallGuardPermissionStatus(
    locationAlways: await Permission.locationAlways.status,
    activityRecognition: await Permission.activityRecognition.status,
    notification: await Permission.notification.status,
    microphone: await Permission.microphone.status,
    canWakeScreen: await FallGuardService().canUseFullScreenIntent(),
    canShowOverApps: await FallGuardService().canDrawOverlays(),
  );
}

/// Staged FallGuard permission request for Heart Warriors.
///
/// Android requires location-foreground BEFORE location-background (a joint
/// `locationAlways` request on first run is silently ignored on Android 11+),
/// and Samsung/One UI shows one dialog at a time — so request step by step
/// instead of one blind batch:
///
///   1. locationWhenInUse → 2. locationAlways → 3. activityRecognition →
///   4. notification → 5. microphone (Vale Voice, non-critical).
Future<FallGuardPermissionStatus> requestFallGuardPermissions() async {
  if (await Permission.locationWhenInUse.status.isDenied) {
    await Permission.locationWhenInUse.request();
  }
  // Only meaningful after the foreground grant above; skipped otherwise.
  if (await Permission.locationWhenInUse.isGranted) {
    await Permission.locationAlways.request();
  }
  await Permission.activityRecognition.request();
  await Permission.notification.request();
  await Permission.microphone.request();
  return checkFallGuardPermissions();
}

/// Asks the system to exempt Valerion from battery optimizations so One UI /
/// OEM task managers stop killing the FallGuard foreground service. Returns
/// true if the exemption is granted. Safe to call anytime; on platforms
/// without the concept the request resolves immediately.
Future<bool> requestIgnoreBatteryOptimizations() async {
  final status = await Permission.ignoreBatteryOptimizations.status;
  if (status.isGranted) return true;
  final next = await Permission.ignoreBatteryOptimizations.request();
  return next.isGranted;
}
