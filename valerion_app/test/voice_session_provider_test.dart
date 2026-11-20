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
}
