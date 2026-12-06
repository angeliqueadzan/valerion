import 'package:flutter/foundation.dart';

/// Android recogniser errors that mean "the utterance was not captured", so
/// they feed the FR-16 counter. Permission, busy, client, language and rate
/// limit errors are excluded: they are not evidence that the HW tried to speak
/// and was not understood, and counting them could raise a false SOS prompt.
const sttFailureCodes = {
  'error_no_match',
  'error_speech_timeout',
  'error_network',
  'error_network_timeout',
  'error_audio_error',
  'error_server',
  'error_server_disconnected',
};

/// One listening attempt. The recogniser can report the same attempt twice (an
/// error plus an empty final result), which must count once, otherwise a single
/// silent attempt would reach the two-failure threshold.
class SttAttempt {
  bool _closed = false;

  /// True only for the first failure of an attempt that is still open.
  bool claimFailure() {
    if (_closed) return false;
    _closed = true;
    return true;
  }

  /// The HW ended the attempt or it produced a transcript: no failure to count.
  void close() => _closed = true;
}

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
///  - (2026-11-27) the previous unknown is older than [escalationWindow]:
///    a "halo" now and a chatty remark ten minutes later are not one
///    struggling emergency call. Escalation no longer sends the SOS
///    directly either — voice_button.dart asks first with a 15 s
///    countdown, so a missed answer still ends in an SOS.
class VoiceSessionProvider extends ChangeNotifier {
  VoiceSessionProvider({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  /// Backend fail-safe threshold: POST /voice/process escalates to the SOS
  /// interface at >= 2 consecutive unknowns.
  static const escalationThreshold = 2;

  /// Two unknowns only count as consecutive inside this window.
  static const escalationWindow = Duration(minutes: 2);

  final DateTime Function() _clock;
  int _consecutiveUnknown = 0;
  DateTime? _lastUnknownAt;

  int get consecutiveUnknown => _consecutiveUnknown;
  bool get isEscalated => _consecutiveUnknown >= escalationThreshold;

  /// Records one unrecognized/failure round. Returns true when the fail-safe
  /// threshold is reached and the caller must escalate to the SOS interface.
  bool registerUnknown() {
    final now = _clock();
    final last = _lastUnknownAt;
    if (last != null && now.difference(last) > escalationWindow) {
      _consecutiveUnknown = 0;
    }
    _lastUnknownAt = now;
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
    _lastUnknownAt = null;
    notifyListeners();
  }

  /// The HW answered "SAYA TIDAK APA-APA" on the escalation prompt: they are
  /// responsive, so the streak starts over.
  void registerDeclinedSos() => registerSosDispatched();
}
