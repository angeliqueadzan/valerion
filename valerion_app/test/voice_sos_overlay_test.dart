import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/widget/sos_result_overlay.dart';

/// S-7 / FR-16: the voice-escalation SOS overlay renders the escalation
/// reason (subtitle, previously dropped) and one of three send states.
Widget _overlay(Future<bool> sendFuture) => MaterialApp(
      home: VoiceSosOverlay(
        subtitle: 'Perintah suara tidak dikenali dua kali berturut-turut.',
        sendFuture: sendFuture,
      ),
    );

void main() {
  const subtitle = 'Perintah suara tidak dikenali dua kali berturut-turut.';

  testWidgets('rendering: subtitle is rendered verbatim', (tester) async {
    await tester.pumpWidget(_overlay(SynchronousFuture<bool>(true)));
    await tester.pumpAndSettle();
    expect(find.text(subtitle), findsOneWidget);
  });

  testWidgets('send succeeded: status + enabled TUTUP', (tester) async {
    await tester.pumpWidget(_overlay(SynchronousFuture<bool>(true)));
    await tester.pumpAndSettle();
    expect(find.text('SOS TERKIRIM KE GUARDIAN.'), findsOneWidget);
    final close = tester.widget<ElevatedButton>(
        find.ancestor(
            of: find.text('TUTUP'), matching: find.byType(ElevatedButton)));
    expect(close.onPressed, isNotNull);
  });

  testWidgets('send failed: retry guidance + enabled TUTUP', (tester) async {
    await tester.pumpWidget(_overlay(SynchronousFuture<bool>(false)));
    await tester.pumpAndSettle();
    expect(find.textContaining('SOS BELUM TERKIRIM'), findsOneWidget);
    final close = tester.widget<ElevatedButton>(
        find.ancestor(
            of: find.text('TUTUP'), matching: find.byType(ElevatedButton)));
    expect(close.onPressed, isNotNull);
  });

  testWidgets('while sending: progress status and TUTUP disabled',
      (tester) async {
    final completer = Completer<bool>();
    await tester.pumpWidget(_overlay(completer.future));
    await tester.pump();
    expect(find.text('Mengirim SOS ke Guardian...'), findsOneWidget);
    final close = tester.widget<ElevatedButton>(
        find.ancestor(
            of: find.text('TUTUP'), matching: find.byType(ElevatedButton)));
    expect(close.onPressed, isNull,
        reason: 'closing mid-send would leave the outcome unknown');

    // Completing the send re-enables TUTUP with the delivered state.
    completer.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('SOS TERKIRIM KE GUARDIAN.'), findsOneWidget);
    final closeAfter = tester.widget<ElevatedButton>(
        find.ancestor(
            of: find.text('TUTUP'), matching: find.byType(ElevatedButton)));
    expect(closeAfter.onPressed, isNotNull);
  });
}
