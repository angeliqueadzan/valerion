/// Pure analysis functions for the NFR-02 / NFR-03 measurement tools (K-09).
/// No I/O and no Flutter imports, so they are unit-tested in
/// test/nfr_stats_test.dart and reused by the two CLIs next to this folder.
///
/// These functions only ARRANGE measurements taken on real devices. They
/// never produce a number on their own; with no input they report nothing.
library;

// ---------------------------------------------------------------------------
// NFR-02: SOS FCM delivery latency
// ---------------------------------------------------------------------------

/// `[NFR02] t0_sos_confirmed epoch_ms=<ms> detector=<dart|native>`
final _t0Pattern =
    RegExp(r'\[NFR02\] t0_sos_confirmed epoch_ms=(\d+) detector=(\w+)');

/// `[NFR02] t1_fcm_received epoch_ms=<ms> type=<t> sent_ms=<ms> state=<s>`
final _t1Pattern = RegExp(
    r'\[NFR02\] t1_fcm_received epoch_ms=(\d+) type=(\w+) sent_ms=(\d+) state=(\w+)');

class SosSent {
  final int epochMs;
  final String detector;
  const SosSent(this.epochMs, this.detector);
}

class FcmReceived {
  final int epochMs;
  final String type;
  final int sentMs; // FCM's own send time; 0 when the message did not carry it
  final String state;
  const FcmReceived(this.epochMs, this.type, this.sentMs, this.state);
}

/// Every t0 marker in a Heart Warrior logcat capture, in log order.
List<SosSent> parseSosSent(String log) => [
      for (final m in _t0Pattern.allMatches(log))
        SosSent(int.parse(m.group(1)!), m.group(2)!)
    ];

/// Every t1 marker of [type] in a Guardian logcat capture, in log order.
/// A foreground and a background handler can both log the same message;
/// identical (epoch_ms, sent_ms) pairs are reported once.
List<FcmReceived> parseFcmReceived(String log, {String type = 'sos'}) {
  final out = <FcmReceived>[];
  final seen = <String>{};
  for (final m in _t1Pattern.allMatches(log)) {
    if (m.group(2) != type) continue;
    final key = '${m.group(1)}|${m.group(3)}';
    if (!seen.add(key)) continue;
    out.add(FcmReceived(int.parse(m.group(1)!), m.group(2)!,
        int.parse(m.group(3)!), m.group(4)!));
  }
  return out;
}

class LatencyTrial {
  final int index; // 1-based
  final int t0Ms; // Heart Warrior clock
  final int t1Ms; // Guardian clock
  final int latencyMs; // after clock-offset correction
  final String detector;
  final String state;
  const LatencyTrial(this.index, this.t0Ms, this.t1Ms, this.latencyMs,
      this.detector, this.state);
}

/// Pairs the i-th SOS with the i-th received message and converts both to
/// the PC's clock before subtracting:
///
///   latency = (t1 - guardianOffset) - (t0 - hwOffset)
///
/// where an offset is `device clock - PC clock` in ms, measured by
/// tools/nfr02_capture.sh. Two phones never share a clock; without this
/// correction the "latency" is mostly the difference between their clocks.
///
/// Throws when the two captures do not hold the same number of events —
/// a lost or extra message must be investigated, not paired off by guesswork
/// — or when a pair comes out negative (clock offsets are wrong).
List<LatencyTrial> pairTrials(
  List<SosSent> sent,
  List<FcmReceived> received, {
  required int hwClockOffsetMs,
  required int guardianClockOffsetMs,
}) {
  if (sent.length != received.length) {
    throw StateError(
        'jumlah tidak cocok: ${sent.length} SOS terkirim (t0) vs '
        '${received.length} FCM diterima (t1). Periksa log mentah — '
        'pesan yang hilang adalah temuan, bukan untuk dipasangkan paksa.');
  }
  final trials = <LatencyTrial>[];
  for (var i = 0; i < sent.length; i++) {
    final latency = (received[i].epochMs - guardianClockOffsetMs) -
        (sent[i].epochMs - hwClockOffsetMs);
    if (latency < 0) {
      throw StateError('percobaan ${i + 1}: latensi negatif ($latency ms). '
          'Offset jam salah, atau urutan t0/t1 tidak berpasangan.');
    }
    trials.add(LatencyTrial(i + 1, sent[i].epochMs, received[i].epochMs,
        latency, sent[i].detector, received[i].state));
  }
  return trials;
}

/// Nearest-rank percentile (p in 0..100) of [values]: the smallest value
/// with at least p% of the data at or below it. No interpolation — the
/// result is always one of the measured values. Null for an empty list.
int? percentile(List<int> values, double p) {
  if (values.isEmpty) return null;
  final sorted = [...values]..sort();
  if (p <= 0) return sorted.first;
  final rank = (p / 100 * sorted.length).ceil().clamp(1, sorted.length);
  return sorted[rank - 1];
}

class LatencySummary {
  final int n;
  final int? p50, p95, max, min;
  final bool? pass; // null when there is nothing to judge
  const LatencySummary(this.n, this.p50, this.p95, this.max, this.min, this.pass);
}

/// NFR-02 pass criterion (K-09 §3): max <= limit. Reported with p50/p95 —
/// never as a mean alone.
LatencySummary summarizeLatency(List<int> latenciesMs, {int limitMs = 5000}) {
  if (latenciesMs.isEmpty) {
    return const LatencySummary(0, null, null, null, null, null);
  }
  final sorted = [...latenciesMs]..sort();
  return LatencySummary(sorted.length, percentile(sorted, 50),
      percentile(sorted, 95), sorted.last, sorted.first, sorted.last <= limitMs);
}

// ---------------------------------------------------------------------------
// NFR-03: foreground-service uptime
// ---------------------------------------------------------------------------

/// One poll written by tools/nfr03_uptime.sh.
class UptimeSample {
  final int epochMs; // PC clock
  final bool serviceRunning;
  final bool notificationPresent;
  final int? batteryLevel; // 0..100, null when unreadable
  final bool? plugged; // true = charging/USB power; invalidates battery use
  const UptimeSample(this.epochMs, this.serviceRunning,
      this.notificationPresent, this.batteryLevel, this.plugged);
}

const uptimeCsvHeader =
    'epoch_ms,iso_time,service_running,notification_present,battery_level,plugged';

/// Parses the uptime CSV. Throws on a wrong header; skips blank lines.
List<UptimeSample> parseUptimeCsv(String csv) {
  final lines =
      csv.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (lines.isEmpty || lines.first != uptimeCsvHeader) {
    throw FormatException('header harus: $uptimeCsvHeader');
  }
  final out = <UptimeSample>[];
  for (final line in lines.skip(1)) {
    final c = line.split(',');
    if (c.length < 6) throw FormatException('baris tidak lengkap: $line');
    out.add(UptimeSample(
      int.parse(c[0]),
      c[2] == '1',
      c[3] == '1',
      int.tryParse(c[4]),
      c[5] == '1' ? true : (c[5] == '0' ? false : null),
    ));
  }
  return out;
}

class Gap {
  final int fromMs; // last poll that saw the service
  final int toMs; // first poll that saw it again (or the final poll)
  final bool closed; // false = still down at the end of the capture
  const Gap(this.fromMs, this.toMs, this.closed);
  int get upperBoundMs => toMs - fromMs;
}

class UptimeSummary {
  final int samples;
  final int durationMs;
  final int maxPollIntervalMs;
  final List<Gap> gaps;
  final int? batteryStart, batteryEnd;
  final bool everPlugged;
  final bool notificationMissingWhileRunning;

  const UptimeSummary(
      this.samples,
      this.durationMs,
      this.maxPollIntervalMs,
      this.gaps,
      this.batteryStart,
      this.batteryEnd,
      this.everPlugged,
      this.notificationMissingWhileRunning);

  int get longestGapUpperBoundMs =>
      gaps.fold(0, (m, g) => g.upperBoundMs > m ? g.upperBoundMs : m);

  /// NFR-03 can only be judged when the capture actually covers the required
  /// duration AND polled often enough to see a gap of [maxGapMs]. Otherwise
  /// the honest answer is "undecided", returned as null.
  bool? pass({required int requiredDurationMs, required int maxGapMs}) {
    if (samples < 2 || durationMs < requiredDurationMs) return null;
    if (maxPollIntervalMs > maxGapMs) return null;
    return longestGapUpperBoundMs <= maxGapMs;
  }
}

/// Reduces the polls to gaps. Polling cannot see inside an interval, so a
/// gap's length is only known as an UPPER bound: from the last poll that saw
/// the service to the first poll that saw it again. A stop-and-restart that
/// fits entirely between two polls is invisible — which is why the poll
/// interval must be shorter than the gap that matters.
UptimeSummary summarizeUptime(List<UptimeSample> s) {
  if (s.isEmpty) {
    return const UptimeSummary(0, 0, 0, [], null, null, false, false);
  }
  final gaps = <Gap>[];
  var maxInterval = 0;
  int? lastUp = s.first.serviceRunning ? s.first.epochMs : null;
  var down = !s.first.serviceRunning;
  var downSince = s.first.epochMs;
  var everPlugged = s.first.plugged == true;
  var notifMissing = s.first.serviceRunning && !s.first.notificationPresent;

  for (var i = 1; i < s.length; i++) {
    final interval = s[i].epochMs - s[i - 1].epochMs;
    if (interval > maxInterval) maxInterval = interval;
    if (s[i].plugged == true) everPlugged = true;
    if (s[i].serviceRunning && !s[i].notificationPresent) notifMissing = true;

    if (s[i].serviceRunning) {
      if (down) {
        gaps.add(Gap(lastUp ?? downSince, s[i].epochMs, true));
        down = false;
      }
      lastUp = s[i].epochMs;
    } else if (!down) {
      down = true;
      downSince = s[i].epochMs;
    }
  }
  if (down) gaps.add(Gap(lastUp ?? downSince, s.last.epochMs, false));

  int? firstBattery, lastBattery;
  for (final x in s) {
    if (x.batteryLevel != null) {
      firstBattery ??= x.batteryLevel;
      lastBattery = x.batteryLevel;
    }
  }
  return UptimeSummary(s.length, s.last.epochMs - s.first.epochMs, maxInterval,
      gaps, firstBattery, lastBattery, everPlugged, notifMissing);
}
