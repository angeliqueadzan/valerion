import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/fall_detection/fall_detector.dart';
import 'package:valerion_app/fall_detection/fall_trace.dart';

/// K-06: Dart half of the Dart<->Kotlin parity check. Replays REAL recorded
/// traces and compares each episode's verdict with expected.json. The Kotlin
/// half (NativeFallDetectorParityTest.kt) reads the same files.
///
/// There are no recordings yet, so this file currently produces one skipped
/// test with the reason printed. That is intended: a parity test that is
/// green without data would be worse than one that is visibly skipped.
/// Never add synthetic CSVs to make it run.
const _dir = 'test/fixtures/fall_traces';

/// `confirmed_then_cancelled` is `confirmed` as far as the math goes: the
/// cancel is a user action on the countdown, tested separately.
String _mathVerdict(String expected) =>
    expected == 'confirmed_then_cancelled' ? verdictConfirmed : expected;

void main() {
  final expectedFile = File('$_dir/expected.json');
  if (!expectedFile.existsSync()) {
    test('fall trace parity (Dart)', () {},
        skip: 'belum ada rekaman nyata: $_dir/expected.json tidak ada '
            '(lihat $_dir/README.md). Paritas: Not measured.');
    return;
  }

  final expectations =
      jsonDecode(expectedFile.readAsStringSync()) as Map<String, dynamic>;

  test('expected.json lists at least one recording', () {
    expect(expectations, isNotEmpty);
  });

  for (final entry in expectations.entries) {
    final csv = File('$_dir/${entry.key}');
    final want = (entry.value as List).cast<Map<String, dynamic>>();

    test('parity: ${entry.key}', () {
      final episodes = loadCsv(csv.path);
      expect(episodes.length, want.length,
          reason: 'jumlah episode di CSV berbeda dari expected.json');
      for (var i = 0; i < episodes.length; i++) {
        expect(episodes[i].label, want[i]['label'],
            reason: 'label episode ${i + 1}');
        final confirmed = predictFall(
          episodes[i],
          defaultImpactThresholdG,
          defaultGyroConfirmThresholdRadPerSec,
        );
        expect(
          verdictFor(episodes[i], confirmed),
          _mathVerdict(want[i]['verdict'] as String),
          reason: 'verdict episode ${i + 1} (${want[i]['label']})',
        );
      }
    },
        // A listed-but-missing CSV is a broken fixture set, not a reason to
        // skip quietly: only the "no recordings at all" case above skips.
        skip: false);
  }
}
