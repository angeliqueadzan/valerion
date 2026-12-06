import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../../config/theme.dart';
import '../../model/voice_command.dart';
import '../../provider/silent_mode_provider.dart';
import '../../provider/voice_session_provider.dart';
import '../../service/api_service.dart';
import '../../service/connectivity_service.dart';
import '../../widget/ios_widgets.dart';

class ValeVoiceButton extends StatefulWidget {
  /// Sends the Red Alert SOS to the Guardian and reports whether it was
  /// delivered. Called when Vale decides SOS must go out: DARURAT heard, two
  /// unrecognised/failed commands in a row, or no internet. The send runs in
  /// the background while this page stays open and keeps listening; progress
  /// and result are shown here as a status pop-up (see [_SendBanner]).
  final Future<bool> Function({String? subtitle})? onTriggerSOS;

  /// Sends the Yellow Alert and reports whether it was delivered. Called only
  /// after the HW confirmed on this page (CLAUDE.md L6: "GEJALA intent + Heart
  /// Warrior confirmation"). [symptoms] is the raw transcript.
  final Future<bool> Function(String symptoms)? onTriggerYellowAlert;

  const ValeVoiceButton(
      {super.key, this.onTriggerSOS, this.onTriggerYellowAlert});

  @override
  State<ValeVoiceButton> createState() => _ValeVoiceButtonState();
}

class _ValeVoiceButtonState extends State<ValeVoiceButton> {
  final _api = ApiService();
  final _connectivity = ConnectivityService();
  final _speech = stt.SpeechToText();
  final _tts = FlutterTts();
  bool _ttsReady = false;

  bool _isListening = false;
  bool _isProcessing = false;
  bool _speechInitialized = false;
  bool _speechAvailable = true;
  bool _permissionPermanentlyDenied = false;
  bool _isOffline = false;
  VoiceCommandResponse? _response;

  /// What the speech recogniser heard, shown back to the user so they can see
  /// Vale understood them. Kept on screen only; it is never logged.
  String _heard = '';
  Timer? _listenTimeoutTimer;
  StreamSubscription<bool>? _connectivitySub;
  SttAttempt _attempt = SttAttempt();
  int _lastPartialEpochMs = 0;
  String _lastPartialText = '';

  /// The Guardian send currently shown as a pop-up, if any. A new send bumps
  /// [_sendToken] so a slow earlier send can never overwrite a newer status.
  _SendStatus? _send;
  int _sendToken = 0;
  Timer? _sendClearTimer;

  /// GEJALA heard and waiting for the HW's yes/no, shown inline on this page
  /// so Vale stays open and responsive while the HW decides.
  String? _pendingYellow;

  /// FR-16 escalation awaiting the HW's answer: the subtitle to send with
  /// the SOS, and the seconds left before it is sent anyway. Null when idle.
  String? _pendingSosSubtitle;
  int _pendingSosSeconds = 0;
  Timer? _pendingSosTimer;
  static const _sosConfirmSeconds = 15;

  @override
  void initState() {
    super.initState();
    _checkConnectivity();
    _connectivitySub = _connectivity.onConnectivityChanged.listen((online) {
      if (mounted) setState(() => _isOffline = !online);
    });
    _initTts();
    // Opening Vale starts listening straight away: one tap, not two.
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoStartListening());
  }

  /// Starts listening as soon as the page opens. Not when offline: tapping the
  /// microphone while offline deliberately escalates to SOS (FR-16), and merely
  /// OPENING Vale without a connection must never send an emergency by itself.
  Future<void> _autoStartListening() async {
    await _checkConnectivity();
    if (!mounted || _isOffline || _isListening || _permissionPermanentlyDenied) {
      return;
    }
    await _onMicPressed();
  }

  /// Vale speaks her response (the intent card's message) so a low-vision or
  /// non-reading HW still gets feedback, not just text. Gated on Silent Mode
  /// at speak time (CLAUDE.md <silent-mode>: it mutes Vale Voice audio, never
  /// the SOS alarm — unaffected here, this never touches FallAlarmService).
  Future<void> _initTts() async {
    try {
      await _tts.setLanguage('id-ID');
      await _tts.setSpeechRate(0.45); // slower than default — elderly users.
      await _tts.setVolume(1.0);
      _ttsReady = true;
    } catch (e) {
      debugPrint('[ValeVoice] TTS init failed: $e');
    }
  }

  Future<void> _speak(String text) async {
    if (!_ttsReady || text.isEmpty || !mounted) return;
    if (context.read<SilentModeProvider>().isSilentMode) return;
    try {
      await _tts.stop();
      await _tts.speak(text);
    } catch (e) {
      debugPrint('[ValeVoice] TTS speak failed: $e');
    }
  }

  Future<void> _checkConnectivity() async {
    final online = await _connectivity.isOnline();
    if (!mounted) return;
    setState(() => _isOffline = !online);
  }

  Future<bool> _ensureSpeechReady() async {
    final status = await Permission.microphone.status;
    if (status.isPermanentlyDenied) {
      if (mounted) setState(() => _permissionPermanentlyDenied = true);
      return false;
    }
    if (!status.isGranted) {
      final result = await Permission.microphone.request();
      if (result.isPermanentlyDenied) {
        if (mounted) setState(() => _permissionPermanentlyDenied = true);
        return false;
      }
      if (!result.isGranted) {
        return false;
      }
    }

    if (_speechInitialized) return _speechAvailable;

    bool available = false;
    try {
      available = await _speech.initialize(
        onError: _onSttError,
        onStatus: _onSttStatus,
      );
    } catch (e) {
      debugPrint('[ValeVoice] STT initialize threw: $e');
      available = false;
    }

    if (mounted) {
      setState(() {
        _speechInitialized = true;
        _speechAvailable = available;
      });
    } else {
      _speechInitialized = true;
      _speechAvailable = available;
    }

    if (!available) {
      debugPrint('[ValeVoice] STT not available on this device.');
    }

    return available;
  }

  void _onSttError(SpeechRecognitionError e) {
    debugPrint('[ValeVoice] STT error: ${e.errorMsg}');
    if (!mounted) return;
    setState(() => _isListening = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text('Kesalahan suara: ${e.errorMsg}'),
          backgroundColor: ValerionTheme.coralRed),
    );
    if (sttFailureCodes.contains(e.errorMsg)) _registerSttFailure(e.errorMsg);
  }

  void _onSttStatus(String status) {
    if ((status == 'done' || status == 'notListening') && mounted) {
      setState(() => _isListening = false);
    }
  }

  /// FR-16: a recogniser failure counts like an unrecognised command, so two in
  /// a row open the same confirm-then-send SOS prompt.
  void _registerSttFailure(String reason) {
    if (!mounted || !_attempt.claimFailure()) return;
    final vsp = context.read<VoiceSessionProvider>();
    final escalated = vsp.registerUnknown();
    debugPrint('[ValeVoice] stt_failure=$reason '
        'consecutive=${vsp.consecutiveUnknown} -> '
        '${escalated ? 'sos' : 'retry'}');
    if (escalated) {
      _askBeforeSos(
          'Suara tidak tertangkap dua kali berturut-turut. SOS dikirim otomatis.');
    }
  }

  Future<void> _onMicPressed() async {
    if (_isProcessing) return;

    await _checkConnectivity();
    if (_isOffline) {
      _triggerSOS(
          subtitle:
              'Tidak ada koneksi internet. Gunakan tombol SOS untuk memanggil bantuan.');
      return;
    }

    if (_isListening) {
      // Stopping by hand is a responsive choice, not a recognition failure.
      _attempt.close();
      _stopListening();
      return;
    }

    if (_permissionPermanentlyDenied) {
      _showPermissionDeniedDialog();
      return;
    }

    final ready = await _ensureSpeechReady();
    if (!ready) {
      if (_permissionPermanentlyDenied) {
        _showPermissionDeniedDialog();
      }
      return;
    }

    if (!mounted) return;
    setState(() => _isListening = true);

    _listenTimeoutTimer?.cancel();
    _listenTimeoutTimer = Timer(const Duration(seconds: 10), _stopListening);

    _attempt = SttAttempt();
    _lastPartialEpochMs = 0;
    _lastPartialText = '';
    // SpeechToText is a singleton and initialize() ignores new listeners once
    // it has succeeded, so a reopened Vale page must attach its own.
    _speech.errorListener = _onSttError;
    _speech.statusListener = _onSttStatus;

    await _speech.listen(
      localeId: 'id-ID',
      listenOptions:
          stt.SpeechListenOptions(listenMode: stt.ListenMode.confirmation),
      onResult: (result) {
        if (!result.finalResult) {
          final partial = result.recognizedWords.trim();
          if (partial.isNotEmpty && partial != _lastPartialText) {
            _lastPartialText = partial;
            _lastPartialEpochMs = DateTime.now().millisecondsSinceEpoch;
          }
          return;
        }
        final sttFinalMs = DateTime.now().millisecondsSinceEpoch;
        final lastSpeechMs = _lastPartialEpochMs;
        _listenTimeoutTimer?.cancel();
        if (mounted) setState(() => _isListening = false);
        _processTranscript(
          result.recognizedWords,
          sttFinalMs: sttFinalMs,
          lastSpeechMs: lastSpeechMs,
        );
      },
    );
  }

  void _stopListening() {
    _listenTimeoutTimer?.cancel();
    if (_speech.isListening) _speech.stop();
    if (mounted) setState(() => _isListening = false);
  }

  Future<void> _showPermissionDeniedDialog() async {
    final open = await showValerionConfirm(
      context,
      icon: Icons.mic_off_rounded,
      iconColor: ValerionTheme.accentAmber,
      title: 'Izin Mikrofon Diperlukan',
      message: 'Vale membutuhkan akses mikrofon untuk mendengar perintah suara '
          'Anda. Aktifkan izin mikrofon di Pengaturan aplikasi.',
      confirmLabel: 'BUKA PENGATURAN',
      cancelLabel: 'NANTI',
    );
    if (open == true) await openAppSettings();
  }

  Future<void> _processTranscript(
    String transcript, {
    int? sttFinalMs,
    int lastSpeechMs = 0,
  }) async {
    if (transcript.trim().isEmpty) {
      _registerSttFailure('empty_result');
      return;
    }
    _attempt.close();
    final t0Ms = sttFinalMs ?? DateTime.now().millisecondsSinceEpoch;
    final sw = Stopwatch()..start();
    final transcriptLen = transcript.trim().length;
    var apiMs = -1;
    var outcome = 'ok';

    setState(() {
      _isProcessing = true;
      _heard = transcript.trim();
    });

    // FR-16: the unknown-counter lives in VoiceSessionProvider, OUTSIDE the
    // sheet's State, so ">= 2 consecutive" survives closing and reopening the
    // sheet (two TIDAK_DIKENAL in two separate sessions still escalate).
    final vsp = context.read<VoiceSessionProvider>();

    try {
      final resp = await _api.post('/voice/process', {
        'transcript': transcript,
        'consecutive_unknown': vsp.consecutiveUnknown,
      });
      apiMs = sw.elapsedMilliseconds;
      _response = VoiceCommandResponse.fromJson(resp);
      unawaited(_speak(_response!.message));

      if (_response!.isDARURAT) {
        // BT-05/D-03: "antarmuka SOS tampil" — the voice DARURAT path shows
        // the same full-screen overlay as the FR-16 escalation.
        _triggerSOS(subtitle: 'Perintah darurat dikenali. SOS dikirim sekarang.');
      } else if (_response!.isOBAT) {
        _navigateToMedication();
      } else if (_response!.isGEJALA) {
        vsp.registerRecognized();
        _triggerYellowAlert(transcript);
      } else if (_response!.isTIDAK_DIKENAL) {
        if (vsp.registerUnknown()) {
          _askBeforeSos(
              'Perintah suara tidak dikenali dua kali berturut-turut. SOS dikirim otomatis.');
        }
      } else {
        // BANTUAN lands here — the backend already notifies the Guardian
        // server-side (voice_service.go) regardless of what the client does
        // with the response; the spoken message above is the HW-facing
        // confirmation. Nothing further to do client-side.
        vsp.registerRecognized();
      }
    } catch (e) {
      outcome = 'error';
      apiMs = sw.elapsedMilliseconds;
      // Fail-safe policy: a classification failure is escalated exactly like
      // TIDAK_DIKENAL (same counter, same two-in-a-row SOS) but is LOGGED as a
      // failure and never turned into a label. The backend answers 502
      // `classification_failed` for timeout / non-2xx / malformed / out-of-enum
      // (voice_handler.go); a transport error reaches this same path because an
      // utterance nobody managed to classify must not be silently dropped.
      final failure = e is ApiException && e.message == 'classification_failed'
          ? 'classification_failed(status=${e.statusCode})'
          : 'transport(${e is ApiException ? 'status=${e.statusCode}' : e.runtimeType})';
      final escalated = vsp.registerUnknown();
      debugPrint('[ValeVoice] classification_failure=$failure '
          'consecutive=${vsp.consecutiveUnknown} -> '
          '${escalated ? 'sos' : 'retry'}');
      _response = VoiceCommandResponse(
        intent: 'error',
        action: 'none',
        message: 'Gagal memproses perintah.',
        showSOS: escalated,
      );
      unawaited(_speak(_response!.message));
      if (escalated) {
        _askBeforeSos(
            'Perintah suara tidak dapat diproses dua kali berturut-turut. SOS dikirim otomatis.');
      }
    }

    if (mounted) setState(() => _isProcessing = false);

    final intent = _response?.intent ?? 'error';
    final action = _response?.action ?? 'none';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final uiMs = sw.elapsedMilliseconds;
      final sttFinalizeMs = lastSpeechMs > 0 ? (t0Ms - lastSpeechMs) : -1;
      final speechToUiMs = lastSpeechMs > 0 ? (sttFinalizeMs + uiMs) : -1;
      debugPrint('[NFR01] t0_ms=$t0Ms outcome=$outcome intent=$intent '
          'action=$action transcript_len=$transcriptLen '
          'api_ms=$apiMs stt_to_ui_ms=$uiMs '
          'stt_finalize_ms=$sttFinalizeMs speech_to_ui_ms=$speechToUiMs');
    });
  }

  /// FR-16 escalation with a confirmation step (decision 2026-11-27): small
  /// talk such as "halo" is TIDAK_DIKENAL by design (bounded classifier, L2),
  /// so two of them used to send an SOS straight away. Now the HW is asked
  /// first; no answer within [_sosConfirmSeconds] still sends it, so an HW
  /// who cannot respond is never left without help. DARURAT is unaffected.
  void _askBeforeSos(String subtitle) {
    if (_pendingSosSubtitle != null) return;
    _pendingSosTimer?.cancel();
    setState(() {
      _pendingSosSubtitle = subtitle;
      _pendingSosSeconds = _sosConfirmSeconds;
    });
    unawaited(_speak(
        'Vale belum mengerti. Apakah Anda butuh bantuan? Jika tidak ada jawaban, SOS akan dikirim.'));
    _pendingSosTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _pendingSosSeconds--);
      if (_pendingSosSeconds <= 0) _sendPendingSos();
    });
  }

  void _sendPendingSos() {
    final subtitle = _pendingSosSubtitle;
    _pendingSosTimer?.cancel();
    if (subtitle == null) return;
    setState(() => _pendingSosSubtitle = null);
    _triggerSOS(subtitle: subtitle);
  }

  void _declinePendingSos() {
    _pendingSosTimer?.cancel();
    context.read<VoiceSessionProvider>().registerDeclinedSos();
    setState(() => _pendingSosSubtitle = null);
  }

  void _triggerSOS({String? subtitle}) {
    // FR-16: the escalation fired — reset the cross-session streak (the
    // fail-safe served its purpose).
    context.read<VoiceSessionProvider>().registerSosDispatched();
    final send = widget.onTriggerSOS;
    if (send == null) return;
    // Vale stays open: the send runs in the background and its progress is
    // shown as a pop-up, so the HW can keep talking to Vale meanwhile.
    _dispatchToGuardian(
      title: 'SOS DARURAT',
      reason: subtitle,
      isSos: true,
      send: () => send(subtitle: subtitle),
    );
  }

  /// GEJALA heard: ask for the HW's confirmation inline (L6) instead of
  /// closing Vale for a separate confirmation page.
  void _triggerYellowAlert(String symptoms) {
    if (widget.onTriggerYellowAlert == null) return;
    setState(() => _pendingYellow = symptoms);
  }

  void _confirmYellow(String symptoms) {
    final send = widget.onTriggerYellowAlert;
    setState(() => _pendingYellow = null);
    if (send == null) return;
    _dispatchToGuardian(
      title: 'Lapor gejala',
      reason: symptoms,
      isSos: false,
      send: () => send(symptoms),
    );
  }

  /// Runs [send] in the background and drives the status pop-up:
  /// sending -> sent (auto-hides) or failed (stays, with retry).
  Future<void> _dispatchToGuardian({
    required String title,
    String? reason,
    required bool isSos,
    required Future<bool> Function() send,
  }) async {
    final token = ++_sendToken;
    _sendClearTimer?.cancel();
    void retry() => _dispatchToGuardian(
        title: title, reason: reason, isSos: isSos, send: send);
    setState(() => _send = _SendStatus(
          title: title,
          reason: reason,
          isSos: isSos,
          phase: _SendPhase.sending,
          onRetry: retry,
        ));

    var ok = false;
    try {
      ok = await send();
    } catch (e) {
      // The provider already queues an offline SOS; here the failure only has
      // to be visible, with a retry.
      debugPrint('[ValeVoice] guardian send failed: $e');
    }
    if (!mounted || token != _sendToken) return;
    setState(() => _send = _send?.copyWith(
        phase: ok ? _SendPhase.sent : _SendPhase.failed));
    if (ok) {
      _sendClearTimer = Timer(const Duration(seconds: 8), () {
        if (mounted && token == _sendToken) setState(() => _send = null);
      });
    }
  }

  void _navigateToMedication() {
    // Recognized intent — reset the cross-session streak.
    context.read<VoiceSessionProvider>().registerRecognized();
    Navigator.pop(context);
  }

  @override
  void dispose() {
    _listenTimeoutTimer?.cancel();
    _sendClearTimer?.cancel();
    // Closing Vale is an active, responsive choice by the HW, so a pending
    // escalation is not sent; the streak stays, so the next unknown asks again.
    _pendingSosTimer?.cancel();
    _connectivitySub?.cancel();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // FR-16: watched so the warning chip updates while the cross-session
    // counter lives in VoiceSessionProvider (survives reopening this page).
    final consecutiveUnknown =
        context.watch<VoiceSessionProvider>().consecutiveUnknown;
    final headline = _isProcessing
        ? 'Vale sedang memahami...'
        : _isListening
            ? 'Silakan bicara...'
            : 'Tekan mikrofon, lalu bicara';
    final hint = _isProcessing
        ? null
        : _isListening
            ? 'Vale sedang mendengarkan Anda'
            : 'Katakan perintah Anda dengan jelas';

    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 24, 24),
          child: Column(
            children: [
              const Align(
                alignment: Alignment.centerLeft,
                child: PageBackButton(),
              ),
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(left: 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('VALE VOICE',
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 2,
                                color: ValerionTheme.refTeal)),
                        const SizedBox(height: 10),
                        Text(headline,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                                fontSize: 32,
                                height: 1.15,
                                fontWeight: FontWeight.w800,
                                color: ValerionTheme.darkText)),
                        if (hint != null) ...[
                          const SizedBox(height: 8),
                          Text(hint,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 20,
                                  color: ValerionTheme.mutedText)),
                        ],
                        if (_isOffline)
                          _notice(
                            Icons.wifi_off_rounded,
                            ValerionTheme.refCoralDeep,
                            'Tidak ada koneksi internet. Vale tidak tersedia — tekan mikrofon untuk SOS.',
                          )
                        else if (_speechInitialized &&
                            !_speechAvailable &&
                            !_permissionPermanentlyDenied)
                          _notice(
                            Icons.mic_off_rounded,
                            ValerionTheme.accentAmber,
                            'Perintah suara tidak tersedia di perangkat ini. Gunakan tombol SOS untuk keadaan darurat.',
                          ),
                        if (consecutiveUnknown > 0)
                          _notice(
                            Icons.info_outline_rounded,
                            ValerionTheme.accentAmber,
                            'Peringatan: ${2 - consecutiveUnknown} percobaan tersisa sebelum SOS otomatis',
                          ),
                        if (_pendingSosSubtitle != null) _buildSosConfirm(),
                        if (_pendingYellow != null)
                          _buildYellowConfirm(_pendingYellow!),
                        const SizedBox(height: 24),
                        _MicOrb(
                          listening: _isListening,
                          processing: _isProcessing,
                          onTap: _isProcessing ? null : _onMicPressed,
                        ),
                        const SizedBox(height: 24),
                        if (_response == null) ...[
                          const Text('Coba katakan:',
                              style: TextStyle(
                                  fontSize: 18,
                                  color: ValerionTheme.mutedText)),
                          const SizedBox(height: 10),
                          const Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              _ExampleChip('"Tolong"'),
                              _ExampleChip('"Obat saya"'),
                              _ExampleChip('"Saya pusing"'),
                              _ExampleChip('"Saya jatuh"'),
                            ],
                          ),
                        ] else
                          _buildResponseCard(),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: DialogActionButton(
                  label: 'KEMBALI KE BERANDA',
                  kind: DialogActionKind.secondary,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
        // Status pop-up: floats over the page and never blocks the microphone.
        Positioned(
          top: 60,
          left: 16,
          right: 16,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: _send == null
                ? const SizedBox.shrink()
                : _SendBanner(
                    key: ValueKey(_send!.phase),
                    status: _send!,
                    onDismiss: () => setState(() => _send = null),
                  ),
          ),
        ),
      ],
    );
  }

  /// Inline yes/no for GEJALA. Vale stays open and the microphone stays usable
  /// while the HW decides.
  Widget _buildSosConfirm() {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: ValerionTheme.refCoralDeep, width: 2),
      ),
      child: Column(
        children: [
          const Text('Apakah Anda butuh bantuan?',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: ValerionTheme.darkText)),
          const SizedBox(height: 8),
          Text('SOS dikirim dalam $_pendingSosSeconds detik',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  color: ValerionTheme.refCoralDeep)),
          const SizedBox(height: 16),
          DialogActionButton(
            label: 'SAYA TIDAK APA-APA',
            onPressed: _declinePendingSos,
          ),
          const SizedBox(height: 10),
          DialogActionButton(
            label: 'KIRIM SOS SEKARANG',
            kind: DialogActionKind.secondary,
            onPressed: _sendPendingSos,
          ),
        ],
      ),
    );
  }

  Widget _buildYellowConfirm(String symptoms) {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: ValerionTheme.accentAmber, width: 2),
      ),
      child: Column(
        children: [
          const Text('Beri tahu Guardian?',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: ValerionTheme.darkText)),
          const SizedBox(height: 8),
          Text('Vale mendengar: "$symptoms".',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 20,
                  height: 1.35,
                  color: ValerionTheme.mutedText)),
          const SizedBox(height: 16),
          DialogActionButton(
            label: 'YA, BERI TAHU',
            onPressed: () => _confirmYellow(symptoms),
          ),
          const SizedBox(height: 10),
          DialogActionButton(
            label: 'TIDAK',
            kind: DialogActionKind.secondary,
            onPressed: () => setState(() => _pendingYellow = null),
          ),
        ],
      ),
    );
  }

  Widget _notice(IconData icon, Color color, String text) {
    return Container(
      margin: const EdgeInsets.only(top: 14),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 26, color: color),
          const SizedBox(width: 10),
          Flexible(
            child: Text(text,
                style: const TextStyle(
                    fontSize: 17,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: ValerionTheme.darkText)),
          ),
        ],
      ),
    );
  }

  Widget _buildResponseCard() {
    final r = _response!;
    final color = r.isDARURAT
        ? ValerionTheme.refCoralDeep
        : r.isTIDAK_DIKENAL
            ? ValerionTheme.accentAmber
            : ValerionTheme.refTeal;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_heard.isNotEmpty) ...[
            const Text('Anda berkata',
                style:
                    TextStyle(fontSize: 16, color: ValerionTheme.mutedText)),
            const SizedBox(height: 2),
            Text('"$_heard"',
                style: const TextStyle(
                    fontSize: 20,
                    fontStyle: FontStyle.italic,
                    color: ValerionTheme.darkText)),
            const SizedBox(height: 14),
          ],
          if (r.message.isNotEmpty)
            Text(r.message,
                style: const TextStyle(
                    fontSize: 22,
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                    color: ValerionTheme.darkText)),
          const SizedBox(height: 6),
          // Raw intent stays as a small caption for transparency in demos.
          Text('Intent: ${r.intent}',
              style: const TextStyle(
                  fontSize: 14, color: ValerionTheme.mutedText)),
        ],
      ),
    );
  }
}

enum _SendPhase { sending, sent, failed }

class _SendStatus {
  final String title;
  final String? reason;
  final bool isSos;
  final _SendPhase phase;
  final VoidCallback onRetry;

  const _SendStatus({
    required this.title,
    required this.reason,
    required this.isSos,
    required this.phase,
    required this.onRetry,
  });

  _SendStatus copyWith({_SendPhase? phase}) => _SendStatus(
        title: title,
        reason: reason,
        isSos: isSos,
        phase: phase ?? this.phase,
        onRetry: onRetry,
      );
}

/// The pop-up for a Guardian send: "mengirim" -> "terkirim" (or "belum
/// terkirim" with a retry). It floats over Vale instead of replacing it, so the
/// HW can keep talking while the alert goes out.
class _SendBanner extends StatelessWidget {
  final _SendStatus status;
  final VoidCallback onDismiss;

  const _SendBanner({super.key, required this.status, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final sending = status.phase == _SendPhase.sending;
    final sent = status.phase == _SendPhase.sent;
    final Color bg = sent
        ? ValerionTheme.refLeafDeep
        : status.isSos
            ? ValerionTheme.refCoralDeep
            : ValerionTheme.accentAmber;
    final String headline = sending
        ? (status.isSos
            ? 'Mengirim SOS ke Guardian...'
            : 'Mengirim ke Guardian...')
        : sent
            ? (status.isSos
                ? 'SOS terkirim ke Guardian'
                : 'Guardian sudah diberi tahu')
            : 'Belum terkirim ke Guardian';
    final String? detail = sending
        ? status.reason
        : sent
            ? 'Anda bisa terus berbicara dengan Vale.'
            : 'Periksa koneksi, lalu coba lagi.';

    return Semantics(
      liveRegion: true,
      label: headline,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(24),
          boxShadow: const [
            BoxShadow(
                color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 6)),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (sending)
                  const SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                        color: Colors.white, strokeWidth: 3.5),
                  )
                else
                  Icon(
                      sent
                          ? Icons.check_circle_rounded
                          : Icons.error_outline_rounded,
                      color: Colors.white,
                      size: 32),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(headline,
                      style: const TextStyle(
                          fontSize: 22,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                          color: Colors.white)),
                ),
              ],
            ),
            if (detail != null && detail.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(detail,
                  style: const TextStyle(
                      fontSize: 18, height: 1.3, color: Colors.white)),
            ],
            if (status.phase == _SendPhase.failed) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _BannerButton(
                        label: 'COBA LAGI', onTap: status.onRetry),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _BannerButton(label: 'TUTUP', onTap: onDismiss),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BannerButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _BannerButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.22),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          height: 52,
          child: Center(
            child: Text(label,
                style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: Colors.white)),
          ),
        ),
      ),
    );
  }
}

class _ExampleChip extends StatelessWidget {
  final String text;
  const _ExampleChip(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: ValerionTheme.white,
        borderRadius: BorderRadius.circular(16),
        border: ValerionTheme.cardBorder,
      ),
      child: Text(text,
          style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: ValerionTheme.darkText)),
    );
  }
}

/// The microphone control. While [listening] two rings expand and fade from
/// the core, so "Vale is hearing me" is visible from across the room; the
/// motion runs only while listening, stops the moment it ends, and is skipped
/// entirely when the system "reduce motion" setting is on.
class _MicOrb extends StatefulWidget {
  final bool listening;
  final bool processing;
  final VoidCallback? onTap;

  const _MicOrb({
    required this.listening,
    required this.processing,
    required this.onTap,
  });

  @override
  State<_MicOrb> createState() => _MicOrbState();
}

class _MicOrbState extends State<_MicOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void initState() {
    super.initState();
    if (widget.listening) _pulse.repeat();
  }

  @override
  void didUpdateWidget(_MicOrb old) {
    super.didUpdateWidget(old);
    if (widget.listening && !_pulse.isAnimating) {
      _pulse.repeat();
    } else if (!widget.listening && _pulse.isAnimating) {
      _pulse.stop();
      _pulse.value = 0;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const core = 148.0;
    const span = 252.0;
    final listening = widget.listening;
    final color =
        listening ? ValerionTheme.refCoralDeep : ValerionTheme.refTeal;
    final reduceMotion = MediaQuery.of(context).disableAnimations;

    Widget ring(double phase) {
      return AnimatedBuilder(
        animation: _pulse,
        builder: (_, __) {
          final t = reduceMotion ? 0.5 : (_pulse.value + phase) % 1.0;
          final size = core + (span - core) * t;
          return Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.22 * (1 - t)),
            ),
          );
        },
      );
    }

    return Semantics(
      button: true,
      label: listening ? 'Berhenti mendengarkan' : 'Mulai bicara',
      child: GestureDetector(
        onTap: widget.onTap,
        child: SizedBox(
          width: span,
          height: span,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (listening) ...[ring(0), ring(0.5)] else
                Container(
                  width: core + 44,
                  height: core + 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: color.withValues(alpha: 0.12),
                  ),
                ),
              Container(
                width: core,
                height: core,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
                child: widget.processing
                    ? const Padding(
                        padding: EdgeInsets.all(44),
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 5),
                      )
                    : Icon(
                        listening ? Icons.stop_rounded : Icons.mic_rounded,
                        size: 72,
                        color: Colors.white,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
