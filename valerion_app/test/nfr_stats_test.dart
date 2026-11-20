import 'package:flutter_test/flutter_test.dart';

import '../tools/src/nfr_stats.dart';

/// Tests for the K-09 analysis functions. Every input here is constructed to
/// exercise parsing and arithmetic — none of it is a measurement, and no
/// number in this file may be quoted as an NFR-02 / NFR-03 result.
void main() {
  group('NFR-02 parsing', () {
    const hwLog = '''
11-16 10:00:00.100  1234  1234 I flutter : [FallGuard] detector=dart source=native sampling=50Hz
11-16 10:00:01.000  1234  1234 I flutter : [NFR02] t0_sos_confirmed epoch_ms=1000 detector=dart
11-16 10:00:09.000  1234  1234 I FallGuard: [NFR02] t0_sos_confirmed epoch_ms=9000 detector=native
''';
    const guardianLog = '''
11-16 10:00:02.000  4321  4321 I flutter : [NFR02] t1_fcm_received epoch_ms=2500 type=sos sent_ms=1800 state=background
11-16 10:00:02.001  4321  4321 I flutter : [NFR02] t1_fcm_received epoch_ms=2500 type=sos sent_ms=1800 state=foreground
11-16 10:00:05.000  4321  4321 I flutter : [NFR02] t1_fcm_received epoch_ms=5000 type=bantuan sent_ms=4900 state=background
11-16 10:00:11.000  4321  4321 I flutter : [NFR02] t1_fcm_received epoch_ms=11200 type=sos sent_ms=0 state=background
''';

    test('reads t0 markers from both the Dart and the native detector', () {
      final sent = parseSosSent(hwLog);
      expect(sent.map((s) => s.epochMs), [1000, 9000]);
      expect(sent.map((s) => s.detector), ['dart', 'native']);
    });

    test('reads only SOS t1 markers and drops a duplicated handler log', () {
      final rec = parseFcmReceived(guardianLog);
      expect(rec.map((r) => r.epochMs), [2500, 11200]);
      expect(rec.first.sentMs, 1800);
      expect(rec.first.state, 'background');
    });

    test('no markers -> empty lists, never invented trials', () {
      expect(parseSosSent('nothing here'), isEmpty);
      expect(parseFcmReceived(''), isEmpty);
    });
  });

  group('NFR-02 pairing', () {
    final sent = [const SosSent(1000, 'dart'), const SosSent(9000, 'dart')];
    final rec = [
      const FcmReceived(2500, 'sos', 0, 'background'),
      const FcmReceived(11200, 'sos', 0, 'background'),
    ];

    test('equal clocks: latency = t1 - t0', () {
      final t = pairTrials(sent, rec,
          hwClockOffsetMs: 0, guardianClockOffsetMs: 0);
      expect(t.map((x) => x.latencyMs), [1500, 2200]);
      expect(t.map((x) => x.index), [1, 2]);
    });

    test('clock offsets are removed before subtracting', () {
      // Guardian clock runs 400 ms ahead of the PC, HW clock 100 ms behind:
      // true latency = (2500 - 400) - (1000 + 100) = 1000.
      final t = pairTrials(sent, rec,
          hwClockOffsetMs: -100, guardianClockOffsetMs: 400);
      expect(t.first.latencyMs, 1000);
    });

    test('a lost message is an error, not a shorter table', () {
      expect(
          () => pairTrials(sent, [rec.first],
              hwClockOffsetMs: 0, guardianClockOffsetMs: 0),
          throwsStateError);
    });

    test('negative latency means wrong offsets -> error', () {
      expect(
          () => pairTrials(sent, rec,
              hwClockOffsetMs: 0, guardianClockOffsetMs: 5000),
          throwsStateError);
    });
  });

  group('percentile (nearest rank)', () {
    final v = [for (var i = 1; i <= 20; i++) i * 100]; // 100..2000

    test('p50 / p95 / p100 of 20 values', () {
      expect(percentile(v, 50), 1000); // rank ceil(10) = 10
      expect(percentile(v, 95), 1900); // rank ceil(19) = 19
      expect(percentile(v, 100), 2000);
    });

    test('result is always a measured value, input order is irrelevant', () {
      expect(percentile([900, 100, 500], 50), 500);
      expect(percentile([7], 95), 7);
    });

    test('empty -> null', () => expect(percentile([], 50), isNull));
  });

  group('summarizeLatency', () {
    test('passes only when the MAX is within the limit', () {
      final ok = summarizeLatency([1200, 3000, 5000]);
      expect(ok.pass, true);
      expect(ok.max, 5000);
      expect(ok.p50, 3000);

      // One slow trial fails the run even though p50 and p95-of-many are fine.
      final bad = summarizeLatency([for (var i = 0; i < 19; i++) 800, 5001]);
      expect(bad.pass, false);
      expect(bad.p50, 800);
    });

    test('no trials -> nothing to judge', () {
      final s = summarizeLatency([]);
      expect(s.n, 0);
      expect(s.pass, isNull);
      expect(s.max, isNull);
    });
  });

  group('NFR-03 uptime', () {
    String csv(List<String> rows) => '$uptimeCsvHeader\n${rows.join('\n')}\n';
    String row(int sec, int up, {int notif = 1, int? bat = 80, int plugged = 0}) =>
        '${sec * 1000},x,$up,$notif,${bat ?? ''},$plugged';

    test('wrong header is rejected', () {
      expect(() => parseUptimeCsv('a,b,c\n1,2,3\n'), throwsFormatException);
    });

    test('always up -> no gaps', () {
      final u = summarizeUptime(parseUptimeCsv(
          csv([row(0, 1), row(30, 1), row(60, 1), row(90, 1)])));
      expect(u.gaps, isEmpty);
      expect(u.durationMs, 90000);
      expect(u.maxPollIntervalMs, 30000);
      expect(u.longestGapUpperBoundMs, 0);
    });

    test('a gap is bounded by the polls around it', () {
      // up at 30 s, down at 60 and 90, up again at 120 -> at most 90 s down.
      final u = summarizeUptime(parseUptimeCsv(csv(
          [row(0, 1), row(30, 1), row(60, 0), row(90, 0), row(120, 1)])));
      expect(u.gaps, hasLength(1));
      expect(u.gaps.single.upperBoundMs, 90000);
      expect(u.gaps.single.closed, true);
    });

    test('still down at the end -> open gap', () {
      final u = summarizeUptime(
          parseUptimeCsv(csv([row(0, 1), row(30, 0), row(60, 0)])));
      expect(u.gaps.single.closed, false);
      expect(u.gaps.single.upperBoundMs, 60000);
    });

    test('verdict is undecided when the capture is too short', () {
      final u = summarizeUptime(
          parseUptimeCsv(csv([row(0, 1), row(30, 1), row(60, 1)])));
      expect(u.pass(requiredDurationMs: 8 * 3600 * 1000, maxGapMs: 60000),
          isNull);
    });

    test('verdict is undecided when polling is coarser than the gap rule', () {
      // 10-minute polling cannot check a 1-minute rule.
      final rows = [for (var i = 0; i <= 48; i++) row(i * 600, 1)];
      final u = summarizeUptime(parseUptimeCsv(csv(rows)));
      expect(u.durationMs, 8 * 3600 * 1000);
      expect(u.pass(requiredDurationMs: 8 * 3600 * 1000, maxGapMs: 60000),
          isNull);
    });

    test('long enough, fine-grained, no gap over the limit -> pass; else fail',
        () {
      final good = [for (var i = 0; i <= 960; i++) row(i * 30, 1)]; // 8 h
      expect(
          summarizeUptime(parseUptimeCsv(csv(good)))
              .pass(requiredDurationMs: 8 * 3600 * 1000, maxGapMs: 60000),
          true);

      final bad = [...good];
      for (final i in [100, 101, 102]) {
        bad[i] = row(i * 30, 0);
      }
      expect(
          summarizeUptime(parseUptimeCsv(csv(bad)))
              .pass(requiredDurationMs: 8 * 3600 * 1000, maxGapMs: 60000),
          false);
    });

    test('battery start/end, and a powered run is flagged', () {
      final unplugged = summarizeUptime(parseUptimeCsv(
          csv([row(0, 1, bat: 90), row(30, 1, bat: null), row(60, 1, bat: 84)])));
      expect(unplugged.batteryStart, 90);
      expect(unplugged.batteryEnd, 84);
      expect(unplugged.everPlugged, false);

      final plugged = summarizeUptime(parseUptimeCsv(
          csv([row(0, 1), row(30, 1, plugged: 1), row(60, 1)])));
      expect(plugged.everPlugged, true);
    });

    test('service up without its persistent notification is flagged', () {
      final u = summarizeUptime(
          parseUptimeCsv(csv([row(0, 1), row(30, 1, notif: 0)])));
      expect(u.notificationMissingWhileRunning, true);
    });
  });
}
