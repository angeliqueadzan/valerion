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
  const want = [
    'timestamp_ms',
    'ax',
    'ay',
    'az',
    'gx',
    'gy',
    'gz',
    'label'
  ];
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
bool predictFall(Episode ep, double impactThr, double gyroThr) {
  int? impactAt;
  Sample? lastGyro; // last row that carried any gyro value
  for (final s in ep.samples) {
    if (s.gx != null || s.gy != null || s.gz != null) lastGyro = s;
    final m = fd.accelMagnitudeG(s.ax, s.ay, s.az);
    if (impactAt == null) {
      if (m >= impactThr &&
          fd.gyroConfirmsImpact(lastGyro?.gx, lastGyro?.gy, lastGyro?.gz,
              threshold: gyroThr)) {
        impactAt = s.t;
      }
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
    if (sinceImpact >= stillnessWindowMs) return true;
  }
  return false;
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
