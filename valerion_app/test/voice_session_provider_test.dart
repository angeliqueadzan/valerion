import 'package:flutter_test/flutter_test.dart';
import 'package:valerion_app/provider/voice_session_provider.dart';

/// FR-16: "≥ 2 TIDAK_DIKENAL berturut-turut" must survive the voice sheet
/// being closed and reopened. The counter lives in VoiceSessionProvider,
/// outside the sheet's State, so two unknowns in two SEPARATE sessions
/// escalate exactly like two in one session (audit S-7).
void main() {
  test('two TIDAK_DIKENAL in two separate sheet sessions escalate', () {
    final vsp = VoiceSessionProvider();

    // Session 1: one unrecognized utterance, then the HW closes the sheet.
    // Nothing about closing resets the counter — the provider outlives it.
    final escalateFirst = vsp.registerUnknown();
    expect(escalateFirst, isFalse);
    expect(vsp.consecutiveUnknown, 1);

    // Session 2: a brand-new sheet opens (same provider instance) and the HW
    // is not understood again.
    final escalateSecond = vsp.registerUnknown();
    expect(escalateSecond, isTrue, reason: 'cross-session streak escalates');
    expect(vsp.isEscalated, isTrue);
  });

  test('a recognized intent resets the streak', () {
    final vsp = VoiceSessionProvider();
    vsp.registerUnknown();

    vsp.registerRecognized();
    expect(vsp.consecutiveUnknown, 0);
    expect(vsp.registerUnknown(), isFalse,
        reason: 'a fresh streak needs two rounds again');
  });

  test('SOS escalation resets the streak', () {
    final vsp = VoiceSessionProvider();
    vsp.registerUnknown();
    vsp.registerUnknown();
    expect(vsp.isEscalated, isTrue);

    vsp.registerSosDispatched();
    expect(vsp.consecutiveUnknown, 0);
    expect(vsp.registerUnknown(), isFalse);
  });

  test('registerRecognized on an empty streak does not notify spuriously',
      () {
    final vsp = VoiceSessionProvider();
    var notifications = 0;
    vsp.addListener(() => notifications++);

    vsp.registerRecognized();
    expect(notifications, 0, reason: 'no state change, no notification');
    vsp.registerUnknown();
    expect(notifications, 1);
  });

  // 2026-11-27: "halo" then an unrelated remark much later is not one
  // struggling emergency call.
  test('unknowns further apart than the window do not escalate', () {
    var now = DateTime(2026, 11, 27, 10);
    final vsp = VoiceSessionProvider(clock: () => now);
    expect(vsp.registerUnknown(), isFalse);

    now = now.add(VoiceSessionProvider.escalationWindow +
        const Duration(seconds: 1));
    expect(vsp.registerUnknown(), isFalse,
        reason: 'the old unknown expired, this is a fresh first one');
    expect(vsp.consecutiveUnknown, 1);
  });

  test('two unknowns inside the window still escalate', () {
    var now = DateTime(2026, 11, 27, 10);
    final vsp = VoiceSessionProvider(clock: () => now);
    vsp.registerUnknown();
    now = now.add(const Duration(seconds: 90));
    expect(vsp.registerUnknown(), isTrue);
  });

  test('one attempt reporting twice counts as one failure', () {
    final attempt = SttAttempt();
    expect(attempt.claimFailure(), isTrue);
    expect(attempt.claimFailure(), isFalse);
  });

  test('a closed attempt counts no failure', () {
    final attempt = SttAttempt()..close();
    expect(attempt.claimFailure(), isFalse);
  });

  test('only capture failures feed the counter', () {
    expect(sttFailureCodes, contains('error_no_match'));
    expect(sttFailureCodes, contains('error_speech_timeout'));
    for (final code in ['error_permission', 'error_busy', 'error_client']) {
      expect(sttFailureCodes, isNot(contains(code)));
    }
  });

  test('declining the prompt resets the streak', () {
    final vsp = VoiceSessionProvider();
    vsp.registerUnknown();
    vsp.registerUnknown();
    vsp.registerDeclinedSos();
    expect(vsp.consecutiveUnknown, 0);
    expect(vsp.registerUnknown(), isFalse);
  });
}
