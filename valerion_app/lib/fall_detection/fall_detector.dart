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

/// Free-fall pre-phase gate — OPTIONAL, default OFF (decision 2026-11-27).
///
/// Problem it addresses: the locked rule (impact >= 2.5 G, then 10 s still)
/// cannot tell "the phone was put down hard / dropped a few cm, then lay
/// still" from "the person fell and lies still": a phone on a table is the
/// stillest thing there is. A real fall from standing has a phase before the
/// impact where the body (and the phone with it) is partly in free fall, so
/// the measured magnitude drops well below 1 G. With the gate ON an impact
/// only counts if such a phase ended shortly before it.
///
/// Physics of the default: pure free fall lasts t = sqrt(2h/g), so a 10 cm
/// drop gives ~143 ms (rejected by the 200 ms minimum) and 1 m gives ~450 ms.
///
/// KNOWN RISK, the reason it is OFF by default: slow falls (sliding off a
/// chair, collapsing/fainting) may never dip below the threshold for long
/// enough, and would then be MISSED. These values are experimental
/// variables, not Bab 3 locked values; the baseline is unchanged when OFF.
const defaultFreeFallThresholdG = 0.6;
const defaultFreeFallMinDurationMs = 200;

/// The free-fall phase must have ended at most this long before the impact.
const defaultFreeFallLookbackMs = 1000;

/// Up to this long above the threshold does not split one free-fall phase
/// (a few noisy samples at 50 Hz while the body tumbles).
const defaultFreeFallMaxGapMs = 60;

/// Tracks low-magnitude runs over the accelerometer stream. O(1) time and
/// space per sample. Feed every accelerometer sample (with its time in ms)
/// via [add]; ask [confirmsImpact] at the impact sample BEFORE adding it.
class FreeFallTracker {
  FreeFallTracker({
    this.thresholdG = defaultFreeFallThresholdG,
    this.minDurationMs = defaultFreeFallMinDurationMs,
    this.lookbackMs = defaultFreeFallLookbackMs,
    this.maxGapMs = defaultFreeFallMaxGapMs,
  });

  final double thresholdG;
  final int minDurationMs;
  final int lookbackMs;
  final int maxGapMs;

  int? _runStartMs;
  int? _lastBelowMs;
  int? _qualifiedEndMs;

  void add(int tMs, double magnitudeG) {
    if (magnitudeG > thresholdG) return;
    final last = _lastBelowMs;
    if (_runStartMs == null || last == null || tMs - last > maxGapMs) {
      _runStartMs = tMs;
    }
    _lastBelowMs = tMs;
    if (tMs - _runStartMs! >= minDurationMs) _qualifiedEndMs = tMs;
  }

  bool confirmsImpact(int impactMs) {
    final end = _qualifiedEndMs;
    return end != null && impactMs - end <= lookbackMs;
  }

  void reset() {
    _runStartMs = null;
    _lastBelowMs = null;
    _qualifiedEndMs = null;
  }
}
