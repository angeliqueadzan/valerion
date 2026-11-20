import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:valerion_app/provider/auth_provider.dart';
import 'package:valerion_app/provider/emergency_provider.dart';

/// S-12: the offline pending-SOS queue is persisted under
/// `valerion.emergency.pending_sos` and carries a patient's coordinates and
/// name. Logout must clear it — both the in-memory list and the persisted
/// copy — so the next account on the device cannot see or flush a previous
/// patient's queued emergency.
const _kPendingSos = 'valerion.emergency.pending_sos';
// The persisted key AuthProvider.bootstrap() restores the session from;
// logout's thundering-herd guard only runs the cleanup for an active
// session, so the tests need a token present.
const _kToken = 'valerion.auth.token';

Map<String, dynamic> _queuedSos() => {
      'latitude': -6.97,
      'longitude': 107.63,
      'accuracy_meters': 12.0,
      'battery_level': 40,
      'patient_name': 'Pasien A',
      'source': 'sos_manual',
    };

Future<SharedPreferences> _prefs() => SharedPreferences.getInstance();

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('logout clears the persisted pending-SOS queue via the bound hook',
      () async {
    // Simulate what a previous session persisted before it went offline,
    // plus the live session whose logout must clear it.
    SharedPreferences.setMockInitialValues({
      _kToken: 'tok-1',
      _kPendingSos: jsonEncode([_queuedSos()]),
    });

    final emergency = EmergencyProvider();
    await emergency.loadPendingSos();
    expect(emergency.hasPendingSos, isTrue,
        reason: 'precondition: the queue the previous session left behind');

    final auth = AuthProvider();
    await auth.bootstrap();
    expect(auth.isLoggedIn, isTrue,
        reason: 'precondition: logout only runs for an active session');

    var cleanupCalls = 0;
    auth.bindEmergencyCleanup(() async {
      cleanupCalls++;
      await emergency.clearPendingSos();
    });

    await auth.logout();

    expect(emergency.hasPendingSos, isFalse);
    expect((await _prefs()).getString(_kPendingSos), isNull,
        reason: 'the persisted copy is the cross-account leak');
    expect(cleanupCalls, 1);
  });

  test('logout runs the cleanup exactly once (idempotent guard)', () async {
    SharedPreferences.setMockInitialValues({_kToken: 'tok-1'});
    final auth = AuthProvider();
    await auth.bootstrap();

    var cleanupCalls = 0;
    auth.bindEmergencyCleanup(() async => cleanupCalls++);

    await auth.logout();
    await auth.logout();

    expect(cleanupCalls, 1,
        reason: 'the thundering-herd guard must also bound the cleanup');
  });

  test('a failed cleanup does not block logout (best-effort)', () async {
    SharedPreferences.setMockInitialValues({_kToken: 'tok-1'});
    final auth = AuthProvider();
    await auth.bootstrap();
    auth.bindEmergencyCleanup(() async => throw StateError('prefs locked'));

    await auth.logout(); // must not throw

    expect(auth.isLoggedIn, isFalse,
        reason: 'the session is still fully cleared');
  });
}
