import 'package:flutter/foundation.dart';

/// FR-16 fail-safe counter: how many TIDAK_DIKENAL / classification-failure
/// rounds happened across Vale Voice sheet SESSIONS. The counter lives here,
/// outside the sheet's State, so it survives the sheet being closed and
/// reopened — two unrecognized utterances in two separate sessions escalate
/// to the SOS interface exactly like two in one session (audit S-7, "≥2
/// consecutive" was previously session-scoped and never escalated across
/// sheets).
///
/// Reset points, per the approved FR-16 contract:
///  - a recognized intent (DARURAT/OBAT/GEJALA/BANTUAN) — the user was
///    understood, the streak is moot;
///  - the SOS escalation fires — the fail-safe has served its purpose.
class VoiceSessionProvider extends ChangeNotifier {
  /// Backend fail-safe threshold: POST /voice/process escalates to the SOS
  /// interface at >= 2 consecutive unknowns.
  static const escalationThreshold = 2;

  int _consecutiveUnknown = 0;

  int get consecutiveUnknown => _consecutiveUnknown;
  bool get isEscalated => _consecutiveUnknown >= escalationThreshold;

  /// Records one unrecognized/failure round. Returns true when the fail-safe
  /// threshold is reached and the caller must escalate to the SOS interface.
  bool registerUnknown() {
    _consecutiveUnknown++;
    notifyListeners();
    return isEscalated;
  }

  /// A recognized intent resets the streak.
  void registerRecognized() {
    if (_consecutiveUnknown == 0) return;
    _consecutiveUnknown = 0;
    notifyListeners();
  }

  /// The SOS escalation fired — the streak served its purpose.
  void registerSosDispatched() {
    _consecutiveUnknown = 0;
    notifyListeners();
  }
}
