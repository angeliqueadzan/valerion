import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/config/theme.dart';
import 'package:valerion_app/screen/guardian/activity_screen.dart';
import 'package:valerion_app/screen/guardian/hw_health_form_screen.dart';
import 'package:valerion_app/widget/neumorphic_widgets.dart';

/// NFR-04 evidence for the two tap targets R-05 flagged as below 48 dp
/// (`code/docs/to-do/rendah/R-05_bukti_audit_nfr04.md` §2.2 items 1-2).
///
/// These tests measure the production widgets, not a copy of the layout. The
/// `TactileTap` ancestor is the `InkWell` hit area, so its rendered height is
/// what a finger can actually touch — not the visual padding.
Widget _app(Widget home, {double textScale = 1.0}) {
  return MaterialApp(
    theme: ValerionTheme.theme,
    home: home,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
  );
}

Finder _tapTargetOf(String label) => find.ancestor(
      of: find.text(label),
      matching: find.byType(TactileTap),
    );

Color _chipColor(WidgetTester tester, String label) {
  final ink = tester.widget<Ink>(
      find.ancestor(of: find.text(label), matching: find.byType(Ink)).first);
  return (ink.decoration! as BoxDecoration).color!;
}

void main() {
  testWidgets('activity period chips are >= 48 dp and hittable at the edge',
      (tester) async {
    await tester
        .pumpWidget(_app(const Scaffold(body: ActivityScreen(heartWarriorId: 'hw-1'))));
    await tester.pump(); // failed fetch (test HTTP client answers 400) settles

    for (final label in ['Hari Ini', 'Minggu Ini', 'Bulan Ini']) {
      expect(tester.getSize(_tapTargetOf(label)).height,
          greaterThanOrEqualTo(48.0),
          reason: 'chip "$label"');
    }

    final target = _tapTargetOf('Minggu Ini');
    expect(_chipColor(tester, 'Minggu Ini'), ValerionTheme.white);

    // 2 px below the top edge. The height assertion above is what guards the
    // regression; this proves the extra 4 dp is a live hit area and not a
    // sized-but-dead box.
    await tester.tapAt(tester.getTopLeft(target) +
        Offset(tester.getSize(target).width / 2, 2));
    await tester.pump();

    expect(_chipColor(tester, 'Minggu Ini'), ValerionTheme.deepTeal);
    expect(_chipColor(tester, 'Hari Ini'), ValerionTheme.white);
  });

  testWidgets('comorbidity chips are >= 48 dp and hittable at the edge',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(HwHealthFormScreen(
      heartWarriorId: 'hw-1',
      onSubmitted: () {},
    )));
    await tester.pump();

    expect(find.text('Lainnya'), findsOneWidget);
    expect(tester.getSize(_tapTargetOf('Diabetes')).height,
        greaterThanOrEqualTo(48.0));
    expect(tester.getSize(_tapTargetOf('Lainnya')).height,
        greaterThanOrEqualTo(48.0));

    expect(find.text('Sebutkan penyakit penyerta lainnya'), findsNothing);

    final target = _tapTargetOf('Lainnya');
    await tester.tapAt(tester.getTopLeft(target) +
        Offset(tester.getSize(target).width / 2, 2));
    await tester.pump();

    // The free-text field only exists once "Lainnya" is selected, so this is
    // the behavioural confirmation that the edge tap is a live hit area.
    expect(find.text('Sebutkan penyakit penyerta lainnya'), findsOneWidget);
  });

  testWidgets('both chips keep the 48 dp target at 1.3x text scale',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app(
        const Scaffold(body: ActivityScreen(heartWarriorId: 'hw-1')),
        textScale: 1.3));
    await tester.pump();
    for (final label in ['Hari Ini', 'Minggu Ini', 'Bulan Ini']) {
      expect(tester.getSize(_tapTargetOf(label)).height,
          greaterThanOrEqualTo(48.0),
          reason: 'chip "$label" at 1.3x');
    }

    await tester.pumpWidget(_app(
        HwHealthFormScreen(heartWarriorId: 'hw-1', onSubmitted: () {}),
        textScale: 1.3));
    await tester.pump();
    expect(tester.getSize(_tapTargetOf('Diabetes')).height,
        greaterThanOrEqualTo(48.0));
  });
}
