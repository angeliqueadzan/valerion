import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valerion_app/config/theme.dart';
import 'package:valerion_app/provider/silent_mode_provider.dart';
import 'package:valerion_app/screen/heart_warrior/silent_mode_screen.dart';
import 'package:valerion_app/service/alert_notification_service.dart';

Widget _app(SilentModeProvider provider) {
  return ChangeNotifierProvider.value(
    value: provider,
    child: MaterialApp(
      theme: ValerionTheme.theme,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SilentModeScreen()),
          ),
          child: const Text('buka'),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('Mode Senyap page explains itself, toggles, and goes back',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1080, 4000);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    final provider = SilentModeProvider();
    await tester.pumpWidget(_app(provider));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();

    // The explanation is on the page: what it turns off and what always runs.
    expect(find.text('Mode Senyap MATI'), findsOneWidget);
    expect(find.text('Apa itu Mode Senyap?'), findsOneWidget);
    expect(find.text('SAAT AKTIF, INI DIMATIKAN'), findsOneWidget);
    expect(find.text('Suara Vale'), findsOneWidget);
    expect(find.text('Alarm SOS dan peringatan jatuh'), findsOneWidget);

    // Tapping the card toggles it and the wording follows the state.
    await tester.tap(find.text('Aktifkan Mode Senyap'));
    await tester.pumpAndSettle();
    expect(provider.isSilentMode, isTrue);
    expect(find.text('Mode Senyap AKTIF'), findsOneWidget);

    // Back arrow, top-left, returns to the previous page.
    final back = find.byIcon(Icons.arrow_back_ios_new_rounded);
    expect(back, findsOneWidget);
    expect(tester.getTopLeft(back).dx, lessThan(100),
        reason: 'the arrow sits in the left corner');
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.text('buka'), findsOneWidget);
  });

  test('only the two status notices use the calm info channel', () {
    expect(AlertNotificationService.isInfoType('hw_logged_out'), isTrue);
    expect(AlertNotificationService.isInfoType('hw_location_off'), isTrue);
    // Alarms keep their loud behaviour.
    for (final t in ['sos', 'yellow_alert', 'monitoring_stopped', null, '']) {
      expect(AlertNotificationService.isInfoType(t), isFalse, reason: '$t');
    }
  });
}
