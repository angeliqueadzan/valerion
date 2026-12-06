import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/fall_detection/fall_detector.dart';
import 'package:valerion_app/fall_detection/fall_trace.dart';

/// Free-fall pre-phase gate (problem 3, 2026-11-27, default OFF). Hand-built
/// numeric inputs on either side of the parameters — NOT sensor recordings,
/// so they say nothing about real-world detection rates.
const _g = 9.80665;

Sample _s(int t, double magnitudeG, {double gyro = 2}) =>
    Sample(t, 0, 0, magnitudeG * _g, gyro, 0, 0);

List<Sample> _rest(int from, int seconds) =>
    [for (var i = 0; i < seconds * 50; i++) _s(from + i * 20, 1.0, gyro: 0)];

/// [ms] of low magnitude (0.2 G) at 50 Hz starting at [from].
List<Sample> _freeFall(int from, int ms) =>
    [for (var t = 0; t <= ms; t += 20) _s(from + t, 0.2)];

void main() {
  group('FreeFallTracker', () {
    test('a 200 ms run right before the impact confirms it', () {
      final f = FreeFallTracker();
      for (var t = 0; t <= 200; t += 20) {
        f.add(t, 0.3);
      }
      expect(f.confirmsImpact(220), isTrue);
    });

    test('a ~140 ms run (about a 10 cm drop) does not', () {
      final f = FreeFallTracker();
      for (var t = 0; t <= 140; t += 20) {
        f.add(t, 0.3);
      }
      expect(f.confirmsImpact(160), isFalse);
    });

    test('a phase that ended longer than the lookback ago does not', () {
      final f = FreeFallTracker();
      for (var t = 0; t <= 300; t += 20) {
        f.add(t, 0.3);
      }
      expect(f.confirmsImpact(300 + defaultFreeFallLookbackMs + 1), isFalse);
    });

    test('one noisy sample inside the gap tolerance does not split the run',
        () {
      final f = FreeFallTracker();
      for (var t = 0; t <= 100; t += 20) {
        f.add(t, 0.3);
      }
      f.add(120, 0.9); // above threshold, 20 ms
      for (var t = 140; t <= 220; t += 20) {
        f.add(t, 0.3);
      }
      expect(f.confirmsImpact(240), isTrue);
    });
  });

  group('predictFall with the gate', () {
    final setDown = Episode('nonfall', [
      ..._rest(0, 1),
      _s(1000, 3.0), // phone put down hard: impact without free fall
      ..._rest(1020, 11),
    ]);
    final drop = Episode('fall', [
      ..._rest(0, 1),
      ..._freeFall(1000, 400),
      _s(1420, 4.0),
      ..._rest(1440, 11),
    ]);

    test('gate OFF keeps the baseline: the set-down is confirmed', () {
      expect(predictFall(setDown, 2.5, 1.5), isTrue);
    });

    test('gate ON rejects the impact without a free-fall phase', () {
      expect(predictFall(setDown, 2.5, 1.5, freeFallGate: true), isFalse);
    });

    test('gate ON still confirms an impact after a 400 ms free fall', () {
      expect(predictFall(drop, 2.5, 1.5, freeFallGate: true), isTrue);
      expect(predictFall(drop, 2.5, 1.5), isTrue);
    });
  });
}
