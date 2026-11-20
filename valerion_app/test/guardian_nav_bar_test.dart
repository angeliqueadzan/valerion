import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/widget/guardian_nav_bar.dart';

const _items = [
  GuardianNavBarItem(icon: Icons.home, label: 'Beranda'),
  GuardianNavBarItem(icon: Icons.timeline, label: 'Aktivitas'),
  GuardianNavBarItem(icon: Icons.notifications, label: 'Notifikasi'),
  GuardianNavBarItem(icon: Icons.person, label: 'Profil'),
];

Future<void> _pump(WidgetTester tester,
    {int unread = 0, ValueChanged<int>? onTabSelected}) async {
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      bottomNavigationBar: GuardianNavBar(
        currentIndex: 0,
        items: _items,
        unreadBadgeCount: unread,
        onTabSelected: onTabSelected ?? (_) {},
      ),
    ),
  ));
}

void main() {
  testWidgets('no unread: no badge is rendered', (tester) async {
    await _pump(tester);
    expect(find.text('Notifikasi'), findsOneWidget);
    expect(find.text('3'), findsNothing);
    expect(find.text('9+'), findsNothing);
  });

  testWidgets('unread count renders as a badge pill on the inbox tab',
      (tester) async {
    await _pump(tester, unread: 3);
    expect(find.text('3'), findsOneWidget);
    // The badge sits on the Notifikasi item, above its icon.
    final badge = tester.getTopLeft(find.text('3'));
    final icon = tester.getTopLeft(find.byIcon(Icons.notifications));
    expect(badge.dy, lessThan(icon.dy),
        reason: 'badge must overlay the inbox icon');
  });

  testWidgets('counts above 9 collapse to 9+', (tester) async {
    await _pump(tester, unread: 12);
    expect(find.text('9+'), findsOneWidget);
  });

  testWidgets('tapping a tab reports its index', (tester) async {
    final selected = <int>[];
    await _pump(tester, unread: 2, onTabSelected: (i) => selected.add(i));

    await tester.tap(find.text('Aktivitas'));
    await tester.tap(find.text('Notifikasi'));
    expect(selected, [1, 2]);
  });
}
