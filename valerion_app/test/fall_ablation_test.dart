// Synthetic samples exercise the replay LOGIC only. They are not recordings
// and say nothing about real detection performance.
import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/fall_detection/fall_ablation.dart';
import 'package:valerion_app/fall_detection/fall_trace.dart';

const _g = 9.80665;

/// Builds a 50 Hz trace piece by piece.
class _Trace {
  final samples = <Sample>[];
  int t = 0;

  void add(int ms,
      {double x = 0, double y = 0, double z = 1, double gyro = 0}) {
    for (var i = 0; i < ms ~/ 20; i++) {
      samples.add(Sample(t, x * _g, y * _g, z * _g, gyro, 0, 0));
      t += 20;
    }
  }
}

/// Upright (gravity on y), optional free fall, 4 G impact, then 11 s still
/// either lying flat (gravity on z) or upright again.
_Trace _event(
    {int freeFallMs = 300,
    bool endsFlat = true,
    double gyroAtImpact = 3,
    double gyroBefore = 0,
    int beforeMs = 3000}) {
  final tr = _Trace()
    ..add(beforeMs, y: 1, z: 0)
    ..add(200, y: 1, z: 0, gyro: gyroBefore)
    ..add(freeFallMs, y: 0.1, z: 0)
    ..add(20, y: 0, z: 4, gyro: gyroAtImpact);
  return tr..add(11000, y: endsFlat ? 0 : 1, z: endsFlat ? 1 : 0);
}

List<bool> _alarms(Trial t) =>
    [for (final c in ablationConfigs()) evaluateTrial(t, c, 2.5, 1.5).detected];

void main() {
  test('a free fall that ends lying flat alarms in every configuration', () {
    final tr = _event();
    expect(
        _alarms(Trial('x', tr.samples, 3000)), [true, true, true, true, true]);
  });

  test('no rotation: only the configuration without the gyro gate alarms', () {
    final tr = _event(gyroAtImpact: 0);
    expect(_alarms(Trial('x', tr.samples, null)),
        [true, false, false, false, false]);
  });

  test('a set-down without free fall is rejected from C onwards', () {
    final tr = _event(freeFallMs: 40);
    expect(_alarms(Trial('x', tr.samples, null)),
        [true, true, false, false, false]);
  });

  test('H3 rejects an impact that leaves the orientation unchanged', () {
    final tr = _event(endsFlat: false);
    expect(
        _alarms(Trial('x', tr.samples, null)), [true, true, true, false, true]);
  });

  test('H3 fails open when there is too little history before the impact', () {
    final tr = _event(beforeMs: 200, endsFlat: false);
    expect(_alarms(Trial('x', tr.samples, null))[3], isTrue);
  });

  test('H2 catches rotation that happened just before the impact sample', () {
    final tr = _event(gyroBefore: 3, gyroAtImpact: 0);
    expect(_alarms(Trial('x', tr.samples, 3000)),
        [true, false, false, false, true]);
  });

  test('an alarm before the fall mark is not counted as a hit', () {
    final tr = _event();
    final s = summarize(
        [Trial('late mark', tr.samples, 8000)], ablationConfigs()[1], 2.5, 1.5);
    expect([s.tp, s.fn, s.earlyAlarms], [0, 1, 1]);
  });

  test('repeated alarms in one long recording count toward alarms per hour',
      () {
    // The second impact must fall after the first alarm's 15 s countdown.
    final tr = _event()..add(20000);
    final second = _event();
    for (final s in second.samples) {
      tr.samples.add(Sample(tr.t + s.t, s.ax, s.ay, s.az, s.gx, s.gy, s.gz));
    }
    final s = summarize(
        [Trial('long', tr.samples, null)], ablationConfigs()[1], 2.5, 1.5);
    expect([s.fp, s.tn, s.nonFallAlarms], [1, 0, 2]);
    expect(s.falseAlarmsPerHour, greaterThan(0));
  });

  test('empty classes give undefined rates, not zero', () {
    final s = summarize(
        [Trial('f', _event().samples, 3000)], ablationConfigs()[1], 2.5, 1.5);
    expect(s.sensitivity, 1);
    expect(s.specificity, isNull);
    expect(s.falseAlarmsPerHour, isNull);
  });

  test('Wilson interval matches known values', () {
    final all = wilsonInterval(25, 25)!;
    expect(all.low, closeTo(0.8668, 0.0005));
    expect(all.high, 1);
    final some = wilsonInterval(26, 31)!;
    expect(some.low, closeTo(0.674, 0.001));
    expect(some.high, closeTo(0.929, 0.001));
    expect(wilsonInterval(0, 0), isNull);
  });

  test('a file holding two fall segments is rejected', () {
    final s = _event().samples;
    expect(
        () => Trial.fromEpisodes('two',
            [Episode('fall', s), Episode('nonfall', s), Episode('fall', s)]),
        throwsFormatException);
  });
}
