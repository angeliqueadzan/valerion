/// Pure fall-detection math shared by [FallGuardProvider] (app) and the
/// Bab 4 replay harness (`tools/fall_replay.dart`).
///
/// No Flutter imports — runnable with plain `dart run`. The state machine
/// (timers, countdown, SOS dispatch) stays in the provider; only the
/// threshold math lives here so the evaluated algorithm has a single
/// source of truth.
///
/// THESIS LOCK: default values are fixed by the proposal (Bab 3). Do not
/// change the defaults — sweep them via parameters instead.
library;

import 'dart:math' as math;

/// Locked defaults (Bab 3): impact M >= 2.5 G, stillness |M-1| <= 0.3 G
/// for 10 s, then 15 s countdown. Gyro gate (Bab 4 addition): angular
/// velocity >= 1.5 rad/s inside the impact window.
const defaultImpactThresholdG = 2.5;
const defaultStillnessThresholdG = 0.3;
const defaultGyroConfirmThresholdRadPerSec = 1.5;

/// Fixed sensor sampling rate (decision D2, 2026-11-15). One rate for every
/// source and every hour of the day: an impact peak lasts tens of
/// milliseconds, so a slower rate makes sensitivity depend on which source
/// or hour was active. Must equal RATE_US (20 000 µs) in FallGuardService.kt.
const defaultSamplingHz = 50;
const defaultSamplingPeriod =
    Duration(microseconds: 1000000 ~/ defaultSamplingHz);

/// Standard gravity used to normalize accelerometer readings to G.
const earthGravity = 9.80665;

/// Resultant acceleration magnitude in G: M = sqrt(ax^2+ay^2+az^2) / g.
/// (Persamaan 2.1 naskah.)
double accelMagnitudeG(double x, double y, double z) =>
    math.sqrt(x * x + y * y + z * z) / earthGravity;

/// Angular-velocity magnitude in rad/s.
double gyroMagnitudeRadPerSec(double x, double y, double z) =>
    math.sqrt(x * x + y * y + z * z);

/// Gyro gate for the impact moment: a real fall usually involves
/// significant body rotation, unlike e.g. setting the phone down hard
/// (high impact, low rotation). Null readings (no gyro data yet) fail
/// OPEN so accel-only behaviour is preserved bit-for-bit.
bool gyroConfirmsImpact(double? gx, double? gy, double? gz,
    {double threshold = defaultGyroConfirmThresholdRadPerSec}) {
  if (gx == null || gy == null || gz == null) return true;
  return gyroMagnitudeRadPerSec(gx, gy, gz) >= threshold;
}
