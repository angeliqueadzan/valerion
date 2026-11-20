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
/// CLI only: arguments, threshold grid, table. Parsing and replay live in
/// lib/fall_detection/fall_trace.dart (shared with the K-06 parity test).
///
/// No Flutter imports — plain `dart run`.
library;

import 'dart:io';

import 'package:valerion_app/fall_detection/fall_detector.dart' as fd;
import 'package:valerion_app/fall_detection/fall_trace.dart';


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
