/// NFR-02 analysis (K-09): SOS -> Guardian FCM latency from two logcat
/// captures made by tools/nfr02_capture.sh.
///
/// Run:
///   dart run tools/nfr02_latency.dart <session-dir>
///
/// <session-dir> must contain what nfr02_capture.sh wrote:
///   hw_logcat.txt        Heart Warrior logcat ([NFR02] t0 markers)
///   guardian_logcat.txt  Guardian logcat      ([NFR02] t1 markers)
///   clock_offsets.txt    `hw_offset_ms=<n>` and `guardian_offset_ms=<n>`
///
/// Writes <session-dir>/nfr02_trials.csv and prints p50 / p95 / max.
/// It reports only what is in the logs. No capture -> no numbers.
library;

import 'dart:io';

import 'src/nfr_stats.dart';

const _limitMs = 5000; // NFR-02: max <= 5 s

int _offset(String text, String key) {
  final m = RegExp('^$key=(-?\\d+)', multiLine: true).firstMatch(text);
  if (m == null) throw 'clock_offsets.txt tidak memuat $key';
  return int.parse(m.group(1)!);
}

void main(List<String> args) {
  if (args.length != 1) {
    stderr.writeln('usage: dart run tools/nfr02_latency.dart <session-dir>');
    exit(2);
  }
  final dir = args.first;
  String read(String name) {
    final f = File('$dir/$name');
    if (!f.existsSync()) {
      stderr.writeln('tidak ditemukan: ${f.path}');
      exit(1);
    }
    return f.readAsStringSync();
  }

  final offsets = read('clock_offsets.txt');
  final sent = parseSosSent(read('hw_logcat.txt'));
  final received = parseFcmReceived(read('guardian_logcat.txt'));

  final List<LatencyTrial> trials;
  try {
    trials = pairTrials(sent, received,
        hwClockOffsetMs: _offset(offsets, 'hw_offset_ms'),
        guardianClockOffsetMs: _offset(offsets, 'guardian_offset_ms'));
  } catch (e) {
    stderr.writeln('TIDAK BISA DIANALISIS: $e');
    exit(1);
  }
  if (trials.isEmpty) {
    stderr.writeln('Tidak ada penanda [NFR02] di log. NFR-02: Not measured.');
    exit(1);
  }

  final csv = StringBuffer(
      'trial,t0_hw_epoch_ms,t1_guardian_epoch_ms,latency_ms,detector,guardian_state\n');
  for (final t in trials) {
    csv.writeln('${t.index},${t.t0Ms},${t.t1Ms},${t.latencyMs},'
        '${t.detector},${t.state}');
  }
  File('$dir/nfr02_trials.csv').writeAsStringSync(csv.toString());

  final s = summarizeLatency([for (final t in trials) t.latencyMs],
      limitMs: _limitMs);
  print('NFR-02  sesi: $dir');
  print('percobaan: ${s.n}');
  print('p50=${s.p50} ms  p95=${s.p95} ms  max=${s.max} ms  min=${s.min} ms');
  print('kriteria: max <= $_limitMs ms -> ${s.pass! ? "LULUS" : "TIDAK LULUS"}');
  if (s.n < 20) {
    print('PERINGATAN: protokol meminta 20 percobaan; sesi ini hanya ${s.n}.');
  }
  print('tabel per percobaan: $dir/nfr02_trials.csv');
  print('Catatan: t1 adalah saat handler FCM berjalan (proksi "notifikasi '
      'terlihat"), dan ketelitian dibatasi koreksi offset jam antar-perangkat.');
}
