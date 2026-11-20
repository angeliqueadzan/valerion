import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/fall_detection/fall_trace.dart';

/// Logic tests for verdictFor / impactDetected (K-06). The samples below are
/// hand-built numeric inputs chosen to sit on either side of a threshold —
/// they are NOT sensor recordings and say nothing about real-world detection
/// performance. Recorded traces belong in test/fixtures/fall_traces.
const _g = 9.80665;

/// One sample whose resultant magnitude is exactly [magnitudeG] (all on z).
Sample _s(int t, double magnitudeG, {double? gyro}) =>
    Sample(t, 0, 0, magnitudeG * _g, gyro, gyro == null ? null : 0,
        gyro == null ? null : 0);

/// [seconds] of rest at 1 G, 50 Hz, starting at [from] ms.
List<Sample> _rest(int from, int seconds) =>
    [for (var i = 0; i < seconds * 50; i++) _s(from + i * 20, 1.0, gyro: 0)];

void main() {
  test('no qualifying sample -> no_impact', () {
    final ep = Episode('nonfall', _rest(0, 3));
    expect(impactDetected(ep, 2.5, 1.5), false);
    expect(verdictFor(ep, predictFall(ep, 2.5, 1.5)), verdictNoImpact);
  });

  test('magnitude just under the threshold is not an impact', () {
    final ep = Episode('nonfall', [_s(0, 2.49, gyro: 3), ..._rest(20, 11)]);
    expect(verdictFor(ep, predictFall(ep, 2.5, 1.5)), verdictNoImpact);
  });

  test('impact at exactly the threshold, then >= 10 s still -> confirmed', () {
    final ep = Episode('fall', [_s(0, 2.5, gyro: 1.5), ..._rest(20, 11)]);
    final confirmed = predictFall(ep, 2.5, 1.5);
    expect(confirmed, true);
    expect(verdictFor(ep, confirmed), verdictConfirmed);
  });

  test('impact, then movement inside the window -> impact_no_stillness', () {
    final ep = Episode('nonfall', [
      _s(0, 3.0, gyro: 2),
      ..._rest(20, 4),
      _s(4020, 1.5, gyro: 0), // |M-1| = 0.5 > 0.3 -> suspicion cancelled
      ..._rest(4040, 3),
    ]);
    final confirmed = predictFall(ep, 2.5, 1.5);
    expect(confirmed, false);
    expect(verdictFor(ep, confirmed), verdictImpactNoStillness);
  });

  test('impact, recording ends before 10 s -> impact_no_stillness', () {
    final ep = Episode('fall', [_s(0, 3.0, gyro: 2), ..._rest(20, 9)]);
    expect(verdictFor(ep, predictFall(ep, 2.5, 1.5)), verdictImpactNoStillness);
  });

  test('high magnitude but rotation under the gyro gate -> no_impact', () {
    final ep = Episode('nonfall', [_s(0, 3.0, gyro: 1.49), ..._rest(20, 11)]);
    expect(verdictFor(ep, predictFall(ep, 2.5, 1.5)), verdictNoImpact);
  });

  test('missing gyro on the impact row fails open (accel-only behaviour)', () {
    final ep = Episode('fall', [_s(0, 3.0), ..._rest(20, 11)]);
    expect(verdictFor(ep, predictFall(ep, 2.5, 1.5)), verdictConfirmed);
  });

  // Replay A (2026-11-16): the replay now applies the same 800 ms settle grace
  // as FallGuardProvider and NativeFallDetector, so the input that used to
  // disagree — impact 3 G, bounce at 200 ms, then quiet for 11 s — confirms
  // here too. Mirrors bounceInsideSettleGrace_isStillConfirmedNatively in the
  // Kotlin parity test.
  test('bounce inside the 800 ms settle grace does not cancel the fall', () {
    final ep = Episode('fall', [
      _s(0, 3.0, gyro: 2),
      _s(200, 1.6, gyro: 0),
      for (var i = 0; i < 11 * 50; i++) _s(220 + i * 20, 1.0, gyro: 0),
    ]);
    expect(verdictFor(ep, predictFall(ep, 2.5, 1.5)), verdictConfirmed);
  });

  test('movement after the settle grace still cancels the fall', () {
    final ep = Episode('nonfall', [
      _s(0, 3.0, gyro: 2),
      _s(900, 1.6, gyro: 0),
      for (var i = 0; i < 11 * 50; i++) _s(920 + i * 20, 1.0, gyro: 0),
    ]);
    expect(verdictFor(ep, predictFall(ep, 2.5, 1.5)),
        verdictImpactNoStillness);
  });

  // The gyro gate reads the last gyro value received before the impact, like
  // the app's `_lastRotationRateAt`. A low-rotation sample followed by an
  // impact row with no gyro is therefore NOT a fall; before Replay A the
  // empty gyro on the impact row failed open and confirmed it.
  test('gyro gate uses the last received gyro, not just the impact row', () {
    final ep = Episode('nonfall', [
      _s(0, 1.0, gyro: 0.2),
      _s(20, 3.0), // no gyro on this row
      for (var i = 0; i < 11 * 50; i++) _s(40 + i * 20, 1.0, gyro: 0),
    ]);
    expect(verdictFor(ep, predictFall(ep, 2.5, 1.5)), verdictNoImpact);
  });

  // Sparse recording: the app's 10 s timer fires at the deadline, so movement
  // observed only after it must not retroactively cancel the fall.
  test('movement after the stillness window does not undo confirmation', () {
    final ep = Episode('fall', [
      _s(0, 3.0, gyro: 2),
      _s(12000, 1.6, gyro: 0),
    ]);
    expect(predictFall(ep, 2.5, 1.5), true);
  });

  test('verdictFor honours non-default thresholds', () {
    final ep = Episode('fall', [_s(0, 2.2, gyro: 2), ..._rest(20, 11)]);
    expect(verdictFor(ep, predictFall(ep, 2.5, 1.5)), verdictNoImpact);
    expect(
        verdictFor(ep, predictFall(ep, 2.0, 1.5), impactThr: 2.0),
        verdictConfirmed);
  });
}
