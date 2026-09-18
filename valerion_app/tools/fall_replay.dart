/// Bab 4 replay harness: replays logged accel+gyro traces through the SAME
/// pure detection math the app uses (fall_detection/fall_detector.dart) and
/// prints TPR/FPR/accuracy per threshold combination — source for the ROC
/// table in the thesis.
///
/// Run: dart run tools/fall_replay.dart <log.csv> [--impacts 2.0,2.5,3.0]
///        [--gyros 1.0,1.5,2.0]
///
/// CSV schema (header required):
///   timestamp_ms,ax,ay,az,gx,gy,gz,label
/// - ax/ay/az in m/s^2; gx/gy/gz in rad/s (empty = no gyro sample).
/// - label is `fall` or `nonfall` per trace segment; rows must be grouped
///   so each maximal run of one label is one evaluated episode.
/// - Stillness window mirrors the app: 10 s after impact in sample time.
///
/// No Flutter imports — plain `dart run`.
library;

import 'dart:io';

import 'package:valerion_app/fall_detection/fall_detector.dart' as fd;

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

/// Mirror of FallGuardProvider._processAccelSample in sample time:
/// impact (M >= thr + gyro gate) followed by 10 s of stillness.
bool predictFall(Episode ep, double impactThr, double gyroThr) {
  int? impactAt;
  for (final s in ep.samples) {
    final m = fd.accelMagnitudeG(s.ax, s.ay, s.az);
    if (impactAt == null) {
      if (m >= impactThr &&
          fd.gyroConfirmsImpact(s.gx, s.gy, s.gz, threshold: gyroThr)) {
        impactAt = s.t;
      }
      continue;
    }
    if ((m - 1.0).abs() > fd.defaultStillnessThresholdG) {
      impactAt = null; // movement cancels the suspicion, like the app
      continue;
    }
    if (s.t - impactAt >= stillnessWindowMs) return true;
  }
  return false;
}

void main(List<String> args) {
  if (args.isEmpty || args.contains('-h') || args.contains('--help')) {
    print('usage: dart run tools/fall_replay.dart <log.csv> '
        '[--impacts 2.0,2.5,3.0] [--gyros 1.0,1.5,2.0]');
    exit(args.isEmpty ? 1 : 0);
  }
  var impacts = [fd.defaultImpactThresholdG];
  var gyros = [fd.defaultGyroConfirmThresholdRadPerSec];
  var csv = args.first;
  for (var i = 1; i < args.length; i++) {
    if (args[i] == '--impacts' && i + 1 < args.length) {
      impacts = args[++i].split(',').map(double.parse).toList();
    } else if (args[i] == '--gyros' && i + 1 < args.length) {
      gyros = args[++i].split(',').map(double.parse).toList();
    } else if (!args[i].startsWith('--')) {
      csv = args[i];
    }
  }

  final episodes = loadCsv(csv);
  final falls = episodes.where((e) => e.label == 'fall').length;
  final nonFalls = episodes.length - falls;
  print('episodes=${episodes.length} (fall=$falls, nonfall=$nonFalls) from $csv');
  print('impact_thr | gyro_thr | TP | FP | TN | FN | TPR | FPR | ACC');
  for (final it in impacts) {
    for (final gt in gyros) {
      var tp = 0, fp = 0, tn = 0, fn = 0;
      for (final ep in episodes) {
        final pred = predictFall(ep, it, gt);
        if (ep.label == 'fall') {
          if (pred) {
            tp++;
          } else {
            fn++;
          }
        } else {
          if (pred) {
            fp++;
          } else {
            tn++;
          }
        }
      }
      final tpr = falls == 0 ? 0.0 : tp / falls;
      final fpr = nonFalls == 0 ? 0.0 : fp / nonFalls;
      final acc = episodes.isEmpty
          ? 0.0
          : (tp + tn) / episodes.length;
      print('${it.toStringAsFixed(1).padLeft(10)} | '
          '${gt.toStringAsFixed(1).padLeft(8)} | '
          '${tp.toString().padLeft(2)} | ${fp.toString().padLeft(2)} | '
          '${tn.toString().padLeft(2)} | ${fn.toString().padLeft(2)} | '
          '${tpr.toStringAsFixed(3)} | ${fpr.toStringAsFixed(3)} | '
          '${acc.toStringAsFixed(3)}');
    }
  }
}
