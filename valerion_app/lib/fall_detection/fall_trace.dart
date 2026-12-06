/// Recorded-trace model and replay for FallGuard, shared by the Bab 4 replay
/// CLI (`tools/fall_replay.dart`) and the Dart<->Kotlin parity test (K-06).
///
/// Extracted from tools/fall_replay.dart without changing any logic, so one
/// recording serves three purposes with one parser: parity, the sampling-rate
/// analysis (K-05 §5) and the ROC table. The single intended behaviour change
/// since extraction is Replay A in [predictFall] (2026-11-16), which brought
/// the replay in line with the shipped detectors; replay output produced
/// before that date is not comparable.
///
/// CSV schema (header required, column order fixed):
///   timestamp_ms,ax,ay,az,gx,gy,gz,label
/// - ax/ay/az in m/s^2 (gravity-inclusive); gx/gy/gz in rad/s, empty = no
///   gyro sample.
/// - label is `fall` or `nonfall`; each maximal run of one label is one
///   evaluated episode.
///
/// No Flutter imports — usable from plain `dart run`.
library;

import 'dart:io';
import 'dart:math' as math;

import 'fall_detector.dart' as fd;

const stillnessWindowMs = 10000;

class Sample {
  final int t;
  final double ax, ay, az;
  final double? gx, gy, gz;
  Sample(this.t, this.ax, this.ay, this.az, this.gx, this.gy, this.gz);
}

/// One maximal run of rows sharing a label.
class Episode {
  final String label;
  final List<Sample> samples;
  Episode(this.label, this.samples);
}

double? _num(String s) {
  s = s.trim();
  if (s.isEmpty) return null;
  return double.tryParse(s);
}

List<Episode> loadCsv(String path) {
  final lines = File(path).readAsLinesSync();
  if (lines.isEmpty) throw 'empty CSV: $path';
  final header = lines.first.split(',').map((e) => e.trim()).toList();
  const want = ['timestamp_ms', 'ax', 'ay', 'az', 'gx', 'gy', 'gz', 'label'];
  for (var i = 0; i < want.length; i++) {
    if (i >= header.length || header[i] != want[i]) {
      throw 'bad header — expected ${want.join(",")}';
    }
  }
  final episodes = <Episode>[];
  for (final line in lines.skip(1)) {
    if (line.trim().isEmpty) continue;
    final c = line.split(',');
    if (c.length < 8) continue;
    final t = int.tryParse(c[0].trim());
    final ax = _num(c[1]);
    final ay = _num(c[2]);
    final az = _num(c[3]);
    if (t == null || ax == null || ay == null || az == null) continue;
    final s = Sample(t, ax, ay, az, _num(c[4]), _num(c[5]), _num(c[6]));
    final label = c[7].trim().toLowerCase();
    if (episodes.isEmpty || episodes.last.label != label) {
      episodes.add(Episode(label, [s]));
    } else {
      episodes.last.samples.add(s);
    }
  }
  return episodes;
}

/// Post-impact settle grace, in sample time. Same value as
/// `FallGuardProvider._postImpactSettleGrace` and the native port: a real
/// impact (floor or body) bounces/vibrates for a moment afterwards, and a
/// single sample above the stillness floor during that window used to cancel
/// an otherwise real fall.
const postImpactSettleGraceMs = 800;

/// How long a confirmed fall keeps new impacts ignored: the 15 s countdown.
/// Used only to count repeated alarms in a long recording; a user who cancels
/// earlier would re-arm sooner.
const countdownMs = 15000;

/// H3 "before" window: ends this long before the impact, so the fall itself
/// (free fall, tumbling) is not averaged into the starting orientation.
const orientationBeforeStartMs = 2000;
const orientationBeforeEndMs = 1000;
const orientationMinSamples = 10;

/// Mirror of FallGuardProvider._processAccelSample in sample time:
/// impact (M >= thr + gyro gate) followed by 10 s of stillness.
///
/// Replay A (decision 2026-11-16): this matches the app's state machine.
/// Earlier versions differed in two ways, which made the Bab 4 ROC describe an
/// algorithm no shipped detector ran (K-06 finding):
///   1. the gyro gate read only the impact row; the app and the native port
///      use the last gyro sample received before that moment;
///   2. there was no 800 ms settle grace, so a post-impact bounce cancelled
///      the detection here but not in the app.
/// Movement after the grace but before [stillnessWindowMs] still cancels the
/// suspicion, exactly like the provider's `_resetImpact`.
///
/// [freeFallGate] mirrors FallGuardProvider.enableFreeFallGate (default OFF,
/// 2026-11-27): an impact then only counts after a free-fall phase
/// ([fd.FreeFallTracker]). Off reproduces the baseline bit-for-bit.
///
/// REPLAY-ONLY experimental variants, none of which the app implements:
///  - [useGyroGate] false drops the rotation condition (ablation baseline);
///  - [gyroPeakWindowMs] > 0 (H2) gates on the PEAK angular velocity within
///    that many ms on either side of the impact, instead of the last reading.
///    Online it would delay the decision by up to the same amount;
///  - [minOrientationChangeDeg] > 0 (H3) also requires the mean gravity
///    direction to differ by at least that angle between before the impact and
///    the stillness window. Too little "before" data fails OPEN.
bool predictFall(Episode ep, double impactThr, double gyroThr,
        {bool freeFallGate = false,
        bool useGyroGate = true,
        int gyroPeakWindowMs = 0,
        double minOrientationChangeDeg = 0}) =>
    detectionTimes(ep.samples, impactThr, gyroThr,
            freeFallGate: freeFallGate,
            useGyroGate: useGyroGate,
            gyroPeakWindowMs: gyroPeakWindowMs,
            minOrientationChangeDeg: minOrientationChangeDeg)
        .isNotEmpty;

/// Impact timestamps of every confirmed fall in [samples], in order. Same
/// parameters as [predictFall].
List<int> detectionTimes(List<Sample> samples, double impactThr, double gyroThr,
    {bool freeFallGate = false,
    bool useGyroGate = true,
    int gyroPeakWindowMs = 0,
    double minOrientationChangeDeg = 0}) {
  final detections = <int>[];
  int? impactAt;
  int? ignoreUntil;
  Sample? lastGyro; // last row that carried any gyro value
  final freeFall = fd.FreeFallTracker();
  for (var i = 0; i < samples.length; i++) {
    final s = samples[i];
    if (s.gx != null || s.gy != null || s.gz != null) lastGyro = s;
    final m = fd.accelMagnitudeG(s.ax, s.ay, s.az);
    final freeFallSeen = freeFall.confirmsImpact(s.t);
    freeFall.add(s.t, m);
    if (ignoreUntil != null && s.t < ignoreUntil) continue;
    if (impactAt == null) {
      if (m < impactThr) continue;
      final rotationOk = !useGyroGate ||
          (gyroPeakWindowMs > 0
              ? _peakGyroConfirms(samples, i, gyroPeakWindowMs, gyroThr)
              : fd.gyroConfirmsImpact(lastGyro?.gx, lastGyro?.gy, lastGyro?.gz,
                  threshold: gyroThr));
      if (rotationOk && (!freeFallGate || freeFallSeen)) impactAt = s.t;
      continue;
    }
    final sinceImpact = s.t - impactAt;
    // Settle grace: post-impact bounce is not "the person is moving".
    if (sinceImpact < postImpactSettleGraceMs) continue;
    if (sinceImpact < stillnessWindowMs &&
        (m - 1.0).abs() > fd.defaultStillnessThresholdG) {
      impactAt = null; // movement cancels the suspicion, like the app
      continue;
    }
    if (sinceImpact >= stillnessWindowMs) {
      if (minOrientationChangeDeg > 0) {
        final change = orientationChangeDeg(samples, impactAt, s.t);
        if (change != null && change < minOrientationChangeDeg) {
          impactAt = null;
          continue;
        }
      }
      detections.add(impactAt);
      ignoreUntil = s.t + countdownMs;
      impactAt = null;
    }
  }
  return detections;
}

/// H2: any gyro reading within [windowMs] of sample [at] reaching [threshold].
/// No gyro reading in the window fails OPEN, like the shipped gate.
bool _peakGyroConfirms(
    List<Sample> samples, int at, int windowMs, double threshold) {
  final t = samples[at].t;
  var first = at;
  while (first > 0 && t - samples[first - 1].t <= windowMs) {
    first--;
  }
  var seen = false;
  for (var i = first; i < samples.length && samples[i].t - t <= windowMs; i++) {
    final s = samples[i];
    if (s.gx == null || s.gy == null || s.gz == null) continue;
    seen = true;
    if (fd.gyroMagnitudeRadPerSec(s.gx!, s.gy!, s.gz!) >= threshold) {
      return true;
    }
  }
  return !seen;
}

/// H3: angle in degrees between the mean acceleration before the impact and
/// the mean during the stillness window (settle grace .. [stillEnd]). Null when
/// either side has too little data to say anything.
double? orientationChangeDeg(List<Sample> samples, int impactAt, int stillEnd) {
  final a = _meanAccel(samples, impactAt - orientationBeforeStartMs,
      impactAt - orientationBeforeEndMs);
  final b = _meanAccel(samples, impactAt + postImpactSettleGraceMs, stillEnd);
  if (a == null || b == null) return null;
  final norms = math.sqrt(a.x * a.x + a.y * a.y + a.z * a.z) *
      math.sqrt(b.x * b.x + b.y * b.y + b.z * b.z);
  if (norms == 0) return null;
  final cosine = (a.x * b.x + a.y * b.y + a.z * b.z) / norms;
  return math.acos(cosine.clamp(-1.0, 1.0)) * 180 / math.pi;
}

({double x, double y, double z})? _meanAccel(
    List<Sample> samples, int fromMs, int toMs) {
  var x = 0.0, y = 0.0, z = 0.0, n = 0;
  for (final s in samples) {
    if (s.t < fromMs || s.t > toMs) continue;
    x += s.ax;
    y += s.ay;
    z += s.az;
    n++;
  }
  if (n < orientationMinSamples) return null;
  return (x: x / n, y: y / n, z: z / n);
}

/// The three outcomes the detection MATH can produce for one episode.
/// `confirmed_then_cancelled` is not among them on purpose: cancelling is a
/// user action on the countdown, outside this math.
const verdictNoImpact = 'no_impact';
const verdictImpactNoStillness = 'impact_no_stillness';
const verdictConfirmed = 'confirmed';

/// True when at least one sample qualifies as an impact (magnitude and gyro
/// gate, using the last gyro reading received before that sample — the same
/// rule predictFall applies). The first qualifying sample of an episode is
/// always seen while no suspicion is pending, so this equals "predictFall ever
/// entered the impact state".
bool impactDetected(Episode ep, double impactThr, double gyroThr) {
  Sample? lastGyro;
  for (final s in ep.samples) {
    if (s.gx != null || s.gy != null || s.gz != null) lastGyro = s;
    if (fd.accelMagnitudeG(s.ax, s.ay, s.az) >= impactThr &&
        fd.gyroConfirmsImpact(lastGyro?.gx, lastGyro?.gy, lastGyro?.gz,
            threshold: gyroThr)) {
      return true;
    }
  }
  return false;
}

/// Classifies one episode into a verdict, given predictFall's result for the
/// same thresholds. Separates "nothing happened" from "impact seen, but the
/// 10 s stillness window was not met" — both are `false` in predictFall.
String verdictFor(Episode ep, bool confirmed,
    {double impactThr = fd.defaultImpactThresholdG,
    double gyroThr = fd.defaultGyroConfirmThresholdRadPerSec}) {
  if (confirmed) return verdictConfirmed;
  return impactDetected(ep, impactThr, gyroThr)
      ? verdictImpactNoStillness
      : verdictNoImpact;
}
