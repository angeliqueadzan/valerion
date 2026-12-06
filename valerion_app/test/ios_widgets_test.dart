import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/config/theme.dart';
import 'package:valerion_app/widget/ios_widgets.dart';

/// NFR-04 guard for the shared iOS-style widgets: they are reused across the
/// Heart Warrior (elderly) screens, so the size floors are asserted here once
/// instead of per screen.
Widget _app(Widget home) =>
    MaterialApp(theme: ValerionTheme.theme, home: Scaffold(body: home));

void main() {
  testWidgets('DialogActionButton is >= 60 dp tall and full width',
      (tester) async {
    await tester.pumpWidget(_app(Center(
      child: SizedBox(
        width: 300,
        child: DialogActionButton(label: 'BATAL', onPressed: () {}),
      ),
    )));
    final size = tester.getSize(find.byType(DialogActionButton));
    expect(size.height, greaterThanOrEqualTo(60.0));
    expect(size.width, 300.0);
  });

  testWidgets('GroupedRow keeps an >= 84 dp tap target and fires onTap',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(_app(GroupedSection(children: [
      GroupedRow(
          icon: Icons.sick_outlined,
          title: 'Lapor Gejala',
          onTap: () => taps++),
    ])));
    expect(tester.getSize(find.byType(GroupedRow)).height,
        greaterThanOrEqualTo(84.0));
    await tester.tap(find.text('Lapor Gejala'));
    expect(taps, 1);
  });

  testWidgets('showValerionConfirm resolves true on confirm, false on cancel',
      (tester) async {
    bool? result;
    await tester.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () async => result = await showValerionConfirm(
          context,
          title: 'Yakin?',
          confirmLabel: 'YA',
          cancelLabel: 'TIDAK',
        ),
        child: const Text('buka'),
      ),
    )));

    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    expect(find.text('Yakin?'), findsOneWidget);
    await tester.tap(find.text('YA'));
    await tester.pumpAndSettle();
    expect(result, isTrue);

    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TIDAK'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
  });

  testWidgets('ValerionPage is a full screen with stacked actions',
      (tester) async {
    await tester.pumpWidget(_app(Builder(
      builder: (context) => TextButton(
        onPressed: () => showValerionPage<void>(
          context,
          (_) => ValerionPage(
            title: 'Judul',
            actions: [
              DialogActionButton(label: 'SATU', onPressed: () {}),
              DialogActionButton(label: 'DUA', onPressed: () {}),
            ],
          ),
        ),
        child: const Text('buka'),
      ),
    )));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();

    // A page, not a floating dialog over a dimmed screen.
    expect(find.byType(Dialog), findsNothing);
    final one = tester.getTopLeft(find.text('SATU'));
    final two = tester.getTopLeft(find.text('DUA'));
    expect(two.dy, greaterThan(one.dy), reason: 'actions are stacked, not a row');
  });
}
