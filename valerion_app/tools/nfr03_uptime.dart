/// NFR-03 analysis (K-09): FallGuard foreground-service uptime from the CSV
/// written by tools/nfr03_uptime.sh.
///
/// Run:
///   dart run tools/nfr03_uptime.dart <uptime.csv> [--hours 8] [--max-gap-s 60]
///
/// It reports only what is in the CSV. No capture -> no numbers.
library;

import 'dart:io';

import 'src/nfr_stats.dart';

String _hms(int ms) {
  final s = ms ~/ 1000;
  return '${s ~/ 3600}j ${(s % 3600) ~/ 60}m ${s % 60}d';
}

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tools/nfr03_uptime.dart <uptime.csv> '
        '[--hours 8] [--max-gap-s 60]');
    exit(2);
  }
  var hours = 8.0;
  var maxGapS = 60;
  for (var i = 1; i < args.length - 1; i++) {
    if (args[i] == '--hours') hours = double.parse(args[i + 1]);
    if (args[i] == '--max-gap-s') maxGapS = int.parse(args[i + 1]);
  }

  final file = File(args.first);
  if (!file.existsSync()) {
    stderr.writeln('tidak ditemukan: ${file.path}');
    exit(1);
  }
  final UptimeSummary u;
  try {
    u = summarizeUptime(parseUptimeCsv(file.readAsStringSync()));
  } catch (e) {
    stderr.writeln('TIDAK BISA DIANALISIS: $e');
    exit(1);
  }
  if (u.samples == 0) {
    stderr.writeln('CSV kosong. NFR-03: Not measured.');
    exit(1);
  }

  print('NFR-03  berkas: ${file.path}');
  print('sampel: ${u.samples}  durasi: ${_hms(u.durationMs)}  '
      'jeda polling terpanjang: ${u.maxPollIntervalMs ~/ 1000} d');
  print('gap (service tidak terlihat): ${u.gaps.length}');
  for (final g in u.gaps) {
    print('  - batas atas ${_hms(g.upperBoundMs)} '
        '(${DateTime.fromMillisecondsSinceEpoch(g.fromMs).toIso8601String()} '
        '-> ${DateTime.fromMillisecondsSinceEpoch(g.toMs).toIso8601String()})'
        '${g.closed ? "" : "  [MASIH MATI di akhir rekaman]"}');
  }
  print('gap terpanjang (batas atas): ${_hms(u.longestGapUpperBoundMs)}');
  if (u.notificationMissingWhileRunning) {
    print('PERINGATAN: ada sampel dengan service hidup tetapi notifikasi '
        'persisten tidak terlihat.');
  }

  final verdict = u.pass(
      requiredDurationMs: (hours * 3600 * 1000).round(),
      maxGapMs: maxGapS * 1000);
  if (verdict == null) {
    print('kriteria (>= $hours jam, tanpa gap > $maxGapS d): BELUM BISA '
        'DIPUTUSKAN — durasi rekaman kurang, atau jeda polling lebih panjang '
        'dari gap yang diuji.');
  } else {
    print('kriteria (>= $hours jam, tanpa gap > $maxGapS d): '
        '${verdict ? "LULUS" : "TIDAK LULUS"}');
  }

  // Battery (feeds NFR-10): only meaningful when the phone was never powered.
  if (u.batteryStart == null || u.batteryEnd == null) {
    print('baterai: tidak terbaca');
  } else if (u.everPlugged) {
    print('baterai: ${u.batteryStart}% -> ${u.batteryEnd}% — TIDAK SAH untuk '
        'NFR-10: perangkat sempat terhubung daya (USB). Ulangi lewat adb '
        'nirkabel.');
  } else {
    print('baterai: ${u.batteryStart}% -> ${u.batteryEnd}% '
        '(turun ${u.batteryStart! - u.batteryEnd!} poin dalam '
        '${_hms(u.durationMs)})');
  }
}
