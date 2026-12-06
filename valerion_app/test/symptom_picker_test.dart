import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/config/theme.dart';
import 'package:valerion_app/screen/heart_warrior/symptom_picker_screen.dart';

Widget _app(Widget home) => MaterialApp(theme: ValerionTheme.theme, home: home);

/// Opens the picker from a button and records what it pops with.
Future<void> _open(WidgetTester tester, void Function(String?) onResult) async {
  await tester.pumpWidget(_app(Builder(
    builder: (context) => TextButton(
      onPressed: () async {
        final r = await Navigator.of(context).push<String>(
          MaterialPageRoute(builder: (_) => const SymptomPickerScreen()),
        );
        onResult(r);
      },
      child: const Text('buka'),
    ),
  )));
  await tester.tap(find.text('buka'));
  await tester.pumpAndSettle();
}

void main() {
  test('joinSelectedSymptoms keeps list order regardless of tap order', () {
    expect(joinSelectedSymptoms({'Lemas', 'Pusing'}), 'Pusing, Lemas');
    expect(joinSelectedSymptoms({}), '');
  });

  testWidgets('send button is disabled until a symptom is chosen',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    String? result = 'belum';
    await _open(tester, (r) => result = r);

    final send = find.widgetWithText(InkWell, 'BERI TAHU GUARDIAN');
    expect(
        tester.widget<InkWell>(send).onTap, isNull,
        reason: 'nothing selected yet');

    await tester.tap(find.text('Pusing'));
    await tester.tap(find.text('Lemas'));
    await tester.pump();
    expect(tester.widget<InkWell>(send).onTap, isNotNull);

    await tester.tap(find.text('BERI TAHU GUARDIAN'));
    await tester.pumpAndSettle();
    expect(result, 'Pusing, Lemas');
  });

  testWidgets('going back to the home screen sends nothing', (tester) async {
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    String? result = 'belum';
    await _open(tester, (r) => result = r);
    await tester.tap(find.text('Pusing'));
    await tester.pump();
    await tester.tap(find.text('KEMBALI KE BERANDA'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('every symptom row is >= 76 dp tall', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await _open(tester, (_) {});
    for (final label in kYellowAlertSymptoms) {
      final tile = find.ancestor(
          of: find.text(label), matching: find.byType(InkWell)).first;
      expect(tester.getSize(tile).height, greaterThanOrEqualTo(76.0),
          reason: label);
    }
  });
}
