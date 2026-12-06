/// Bab 4 replay harness: replays logged accel+gyro traces through the SAME
/// pure detection math the app uses (fall_detection/fall_detector.dart) and
/// prints TPR/FPR/accuracy per threshold combination — source for the ROC
/// table in the thesis.
///
/// Run: dart run tools/fall_replay.dart <log.csv> [more.csv ...]
///        [--impacts 2.0,2.5,3.0] [--gyros 1.0,1.5,2.0] [--gate off|on|both]
///
/// --gate selects the optional free-fall gate (default `off`, the baseline).
/// `both` prints one row per setting over the same recordings.
///
/// Ablation (one file = one trial, see fall_ablation.dart):
///   dart run tools/fall_replay.dart --ablation [--per-file] <trial.csv> ...
///        [--orient-deg 45] [--gyro-window-ms 500]
/// Prints configurations A–E with 95% Wilson intervals and false alarms/hour.
///
/// CSV schema (header required):
///   timestamp_ms,ax,ay,az,gx,gy,gz,label
/// - ax/ay/az in m/s^2; gx/gy/gz in rad/s (empty = no gyro sample).
/// - label is `fall` or `nonfall` per trace segment; rows must be grouped
///   so each maximal run of one label is one evaluated episode. Episodes
///   never span two files.
/// - Stillness window mirrors the app: 10 s after impact in sample time.
///
/// CLI only: arguments, threshold grid, table. Parsing and replay live in
/// lib/fall_detection/fall_trace.dart (shared with the K-06 parity test).
///
/// No Flutter imports — plain `dart run`.
library;

import 'dart:io';

import 'package:valerion_app/fall_detection/fall_ablation.dart';
import 'package:valerion_app/fall_detection/fall_detector.dart' as fd;
import 'package:valerion_app/fall_detection/fall_trace.dart';

const _usage =
    'usage: dart run tools/fall_replay.dart <log.csv> [more.csv ...] '
    '[--impacts 2.0,2.5,3.0] [--gyros 1.0,1.5,2.0] [--gate off|on|both]\n'
    '   or: dart run tools/fall_replay.dart --ablation [--per-file] '
    '<trial.csv> ... [--orient-deg 45] [--gyro-window-ms 500]';

const _gateModes = {
  'off': [false],
  'on': [true],
  'both': [false, true],
};

Never _fail(String message) {
  stderr.writeln('$message\n$_usage');
  exit(1);
}

void main(List<String> args) {
  if (args.contains('-h') || args.contains('--help')) {
    print(_usage);
    return;
  }
  var impacts = [fd.defaultImpactThresholdG];
  var gyros = [fd.defaultGyroConfirmThresholdRadPerSec];
  var gates = _gateModes['off']!;
  var gateGiven = false;
  var ablation = false;
  var perFile = false;
  var orientDeg = defaultMinOrientationChangeDeg;
  var gyroWindowMs = defaultGyroPeakWindowMs;
  final ablationOnly = <String>[];
  final files = <String>[];
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (!arg.startsWith('--')) {
      files.add(arg);
      continue;
    }
    if (arg == '--ablation') {
      ablation = true;
      continue;
    }
    if (arg == '--per-file') {
      perFile = true;
      ablationOnly.add(arg);
      continue;
    }
    // A mistyped flag must not silently produce a baseline table.
    if (i + 1 >= args.length) _fail('missing value for $arg');
    final value = args[++i];
    switch (arg) {
      case '--impacts':
        impacts = value.split(',').map(double.parse).toList();
      case '--gyros':
        gyros = value.split(',').map(double.parse).toList();
      case '--gate':
        gates = _gateModes[value] ?? _fail('unknown --gate value: $value');
        gateGiven = true;
      case '--orient-deg':
        orientDeg = double.parse(value);
        ablationOnly.add(arg);
      case '--gyro-window-ms':
        gyroWindowMs = int.parse(value);
        ablationOnly.add(arg);
      default:
        _fail('unknown option: $arg');
    }
  }
  if (files.isEmpty) _fail('no CSV file given');
  if (!ablation && ablationOnly.isNotEmpty) {
    _fail('${ablationOnly.first} needs --ablation');
  }
  if (ablation) {
    if (gateGiven) _fail('--gate has no effect with --ablation');
    if (impacts.length > 1 || gyros.length > 1) {
      _fail('--ablation takes one impact and one gyro threshold');
    }
    if (orientDeg <= 0 || gyroWindowMs <= 0) {
      _fail('--orient-deg and --gyro-window-ms must be positive');
    }
    _runAblation(
        files,
        ablationConfigs(
            gyroPeakWindowMs: gyroWindowMs, minOrientationChangeDeg: orientDeg),
        impacts.single,
        gyros.single,
        perFile: perFile);
    return;
  }

  final episodes = [for (final f in files) ...loadCsv(f)];
  final falls = episodes.where((e) => e.label == 'fall').length;
  final nonFalls = episodes.length - falls;
  print('episodes=${episodes.length} (fall=$falls, nonfall=$nonFalls) '
      'from ${files.length} file(s)');
  print('gate | impact_thr | gyro_thr | TP | FP | TN | FN | TPR | FPR | ACC');
  for (final gate in gates) {
    for (final it in impacts) {
      for (final gt in gyros) {
        var tp = 0, fp = 0, tn = 0, fn = 0;
        for (final ep in episodes) {
          final pred = predictFall(ep, it, gt, freeFallGate: gate);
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
        // No episodes of a class means the rate is undefined, not zero.
        String rate(int n, int d) =>
            d == 0 ? '  n/a' : (n / d).toStringAsFixed(3);
        print('${(gate ? 'on' : 'off').padLeft(4)} | '
            '${it.toStringAsFixed(1).padLeft(10)} | '
            '${gt.toStringAsFixed(1).padLeft(8)} | '
            '${tp.toString().padLeft(2)} | ${fp.toString().padLeft(2)} | '
            '${tn.toString().padLeft(2)} | ${fn.toString().padLeft(2)} | '
            '${rate(tp, falls)} | ${rate(fp, nonFalls)} | '
            '${rate(tp + tn, episodes.length)}');
      }
    }
  }
}

void _runAblation(List<String> files, List<DetectorConfig> configs,
    double impactThr, double gyroThr,
    {required bool perFile}) {
  // The same file twice would silently double its weight.
  final unique = {for (final f in files) File(f).absolute.path};
  if (unique.length != files.length) _fail('a file is listed twice');
  final trials = [for (final f in files) Trial.fromEpisodes(f, loadCsv(f))];
  final falls = trials.where((t) => t.isFall).length;
  print('trials=${trials.length} (fall=$falls, '
      'nonfall=${trials.length - falls})  '
      'impact=$impactThr G  gyro=$gyroThr rad/s');
  for (final c in configs) {
    final extra = [
      if (c.minOrientationChangeDeg > 0)
        'orientation >= ${c.minOrientationChangeDeg} deg',
      if (c.gyroPeakWindowMs > 0) 'gyro window +-${c.gyroPeakWindowMs} ms',
    ].join(', ');
    final s = summarize(trials, c, impactThr, gyroThr);
    print('\n${c.id}: ${c.description}${extra.isEmpty ? '' : ' [$extra]'}');
    print('  TP=${s.tp} FN=${s.fn} TN=${s.tn} FP=${s.fp}');
    print('  sensitivity ${_pct(s.sensitivity)} '
        '${_ci(s.tp, s.tp + s.fn)}');
    print('  specificity ${_pct(s.specificity)} '
        '${_ci(s.tn, s.tn + s.fp)}');
    print('  precision ${_pct(s.precision)}  F1 ${_pct(s.f1)}  '
        'accuracy ${_pct(s.accuracy)}');
    print('  false alarms/hour '
        '${s.falseAlarmsPerHour?.toStringAsFixed(2) ?? 'n/a'} '
        '(${s.nonFallAlarms} in '
        '${(s.nonFallMs / 60000).toStringAsFixed(1)} min non-fall)');
    if (s.earlyAlarms > 0) {
      print('  WARNING: ${s.earlyAlarms} alarm(s) before the fall mark');
    }
  }
  if (!perFile) return;
  print('\nper trial (1 = alarm)');
  print('${configs.map((c) => c.id).join(' ')} | truth   | file');
  for (final t in trials) {
    final marks = configs.map(
        (c) => evaluateTrial(t, c, impactThr, gyroThr).detected ? '1' : '0');
    print('${marks.join(' ')} | ${(t.isFall ? 'fall' : 'nonfall').padRight(7)} '
        '| ${t.name}');
  }
}

String _pct(double? v) =>
    v == null ? 'n/a' : '${(v * 100).toStringAsFixed(1)}%';

String _ci(int successes, int n) {
  final i = wilsonInterval(successes, n);
  return i == null ? '' : '(95% CI ${_pct(i.low)} - ${_pct(i.high)}, n=$n)';
}
