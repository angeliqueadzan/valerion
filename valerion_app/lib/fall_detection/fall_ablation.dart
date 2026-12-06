/// Offline ablation over recorded trials (Bab 4): the same recordings run
/// through a fixed list of detector configurations. Used only by
/// `tools/fall_replay.dart --ablation`; the app does not import this.
///
/// Unit of evaluation: ONE FILE = ONE TRIAL. The detector sees the whole file,
/// so history before the fall mark (free fall, starting orientation) is kept.
///  - fall trial: any row labelled `fall`. Detected only if a confirmed impact
///    lies at or after the first `fall` row, so the mark must precede the fall.
///    Alarms before the mark are reported separately, not counted as hits.
///  - non-fall trial: no `fall` row. Detected = false alarm.
///
/// No Flutter imports — usable from plain `dart run`.
library;

import 'dart:math' as math;

import 'fall_trace.dart';

const defaultGyroPeakWindowMs = 500;
const defaultMinOrientationChangeDeg = 45.0;

class DetectorConfig {
  const DetectorConfig(this.id, this.description,
      {this.useGyroGate = true,
      this.freeFallGate = false,
      this.gyroPeakWindowMs = 0,
      this.minOrientationChangeDeg = 0});

  final String id;
  final String description;
  final bool useGyroGate;
  final bool freeFallGate;
  final int gyroPeakWindowMs;
  final double minOrientationChangeDeg;
}

/// Fixed list, written before any recording was evaluated. A–C exist in the
/// app (B is its default, C the "stricter" switch); D (H3) and E (H2) are
/// replay only. A→B→C are cumulative; D and E each change one thing from C.
List<DetectorConfig> ablationConfigs(
        {int gyroPeakWindowMs = defaultGyroPeakWindowMs,
        double minOrientationChangeDeg = defaultMinOrientationChangeDeg}) =>
    [
      const DetectorConfig('A', 'impact + stillness', useGyroGate: false),
      const DetectorConfig('B', 'A + gyro (app default)'),
      const DetectorConfig('C', 'B + free fall (app strict)',
          freeFallGate: true),
      DetectorConfig('D', 'C + orientation (H3)',
          freeFallGate: true, minOrientationChangeDeg: minOrientationChangeDeg),
      DetectorConfig('E', 'C with gyro peak (H2)',
          freeFallGate: true, gyroPeakWindowMs: gyroPeakWindowMs),
    ];

class Trial {
  Trial(this.name, this.samples, this.fallStartMs);

  factory Trial.fromEpisodes(String name, List<Episode> episodes) {
    final samples = [for (final e in episodes) ...e.samples];
    if (samples.isEmpty) throw FormatException('no samples in $name');
    for (final e in episodes) {
      if (e.label != 'fall' && e.label != 'nonfall') {
        throw FormatException('unknown label "${e.label}" in $name');
      }
    }
    final falls = episodes.where((e) => e.label == 'fall').toList();
    // Two separate fall runs would be two trials squeezed into one file.
    if (falls.length > 1) {
      throw FormatException('more than one fall segment in $name');
    }
    return Trial(
        name, samples, falls.isEmpty ? null : falls.first.samples.first.t);
  }

  final String name;
  final List<Sample> samples;
  final int? fallStartMs;

  bool get isFall => fallStartMs != null;
  int get durationMs => samples.last.t - samples.first.t;
}

class TrialOutcome {
  const TrialOutcome(this.detected, this.falseAlarms);

  /// Fall trial: the fall was caught. Non-fall trial: at least one alarm.
  final bool detected;

  /// Alarms not attributable to the fall (all of them in a non-fall trial).
  final int falseAlarms;
}

TrialOutcome evaluateTrial(
    Trial trial, DetectorConfig c, double impactThr, double gyroThr) {
  final times = detectionTimes(trial.samples, impactThr, gyroThr,
      freeFallGate: c.freeFallGate,
      useGyroGate: c.useGyroGate,
      gyroPeakWindowMs: c.gyroPeakWindowMs,
      minOrientationChangeDeg: c.minOrientationChangeDeg);
  final start = trial.fallStartMs;
  if (start == null) return TrialOutcome(times.isNotEmpty, times.length);
  final before = times.where((t) => t < start).length;
  return TrialOutcome(times.length > before, before);
}

class Summary {
  int tp = 0, fp = 0, tn = 0, fn = 0;

  /// Alarms and recorded time of NON-FALL trials only, for alarms per hour.
  int nonFallAlarms = 0;
  int nonFallMs = 0;

  /// Alarms raised in fall trials before the fall mark.
  int earlyAlarms = 0;

  double? get sensitivity => _ratio(tp, tp + fn);
  double? get specificity => _ratio(tn, tn + fp);
  double? get precision => _ratio(tp, tp + fp);
  double? get f1 => _ratio(2 * tp, 2 * tp + fp + fn);
  double? get accuracy => _ratio(tp + tn, tp + tn + fp + fn);
  double? get falseAlarmsPerHour =>
      nonFallMs == 0 ? null : nonFallAlarms / (nonFallMs / 3600000);
}

/// Null when undefined: an empty class is not a rate of zero.
double? _ratio(int n, int d) => d == 0 ? null : n / d;

Summary summarize(
    List<Trial> trials, DetectorConfig c, double impactThr, double gyroThr) {
  final s = Summary();
  for (final trial in trials) {
    final o = evaluateTrial(trial, c, impactThr, gyroThr);
    if (trial.isFall) {
      o.detected ? s.tp++ : s.fn++;
      s.earlyAlarms += o.falseAlarms;
    } else {
      o.detected ? s.fp++ : s.tn++;
      s.nonFallAlarms += o.falseAlarms;
      s.nonFallMs += trial.durationMs;
    }
  }
  return s;
}

/// Wilson score interval for [successes] out of [n]; 95% by default.
({double low, double high})? wilsonInterval(int successes, int n,
    {double z = 1.959964}) {
  if (n == 0) return null;
  final p = successes / n;
  final z2 = z * z;
  final denom = 1 + z2 / n;
  final centre = (p + z2 / (2 * n)) / denom;
  final half = z * math.sqrt(p * (1 - p) / n + z2 / (4 * n * n)) / denom;
  return (
    low: math.max(0.0, centre - half),
    high: math.min(1.0, centre + half)
  );
}
