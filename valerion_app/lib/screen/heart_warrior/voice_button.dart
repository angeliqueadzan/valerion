import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import '../../config/theme.dart';
import '../../model/voice_command.dart';
import '../../provider/silent_mode_provider.dart';
import '../../provider/voice_session_provider.dart';
import '../../service/api_service.dart';
import '../../service/connectivity_service.dart';

class ValeVoiceButton extends StatefulWidget {
  /// Called when Vale decides SOS must be triggered — either because voice
  /// classification failed twice in a row, or because there is no internet
  /// connection at all. If provided, the parent screen is expected to start
  /// the real full-screen SOS countdown (see HeartWarriorHomeScreen).
  final void Function({String? subtitle})? onTriggerSOS;

  /// Called when Vale classifies GEJALA — the parent screen is expected to
  /// confirm with the HW before actually raising the Yellow Alert (CLAUDE.md
  /// L6: "Yellow Alert is voice-only (GEJALA intent + Heart Warrior
  /// confirmation)"). [symptoms] is the raw transcript.
  final void Function(String symptoms)? onTriggerYellowAlert;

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
  Timer? _listenTimeoutTimer;
  StreamSubscription<bool>? _connectivitySub;

  @override
  void initState() {
    super.initState();
    _checkConnectivity();
    _connectivitySub = _connectivity.onConnectivityChanged.listen((online) {
      if (mounted) setState(() => _isOffline = !online);
    });
    _initTts();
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
        onError: (e) {
          debugPrint('[ValeVoice] STT error: ${e.errorMsg}');
          if (mounted) {
            setState(() => _isListening = false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                  content: Text('Kesalahan suara: ${e.errorMsg}'),
                  backgroundColor: ValerionTheme.coralRed),
            );
          }
        },
        onStatus: (status) {
          if ((status == 'done' || status == 'notListening') && mounted) {
            setState(() => _isListening = false);
          }
        },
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

    await _speech.listen(
      localeId: 'id-ID',
      listenOptions:
          stt.SpeechListenOptions(listenMode: stt.ListenMode.confirmation),
      onResult: (result) {
        if (result.finalResult) {
          _listenTimeoutTimer?.cancel();
          if (mounted) setState(() => _isListening = false);
          _processTranscript(result.recognizedWords);
        }
      },
    );
  }

  void _stopListening() {
    _listenTimeoutTimer?.cancel();
    if (_speech.isListening) _speech.stop();
    if (mounted) setState(() => _isListening = false);
  }

  void _showPermissionDeniedDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('Izin Mikrofon Diperlukan',
            style: TextStyle(fontWeight: FontWeight.bold)),
        content: const Text(
          'Vale membutuhkan akses mikrofon untuk mendengar perintah suara Anda. '
          'Aktifkan izin mikrofon di Pengaturan aplikasi.',
          style: TextStyle(fontSize: 16),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('NANTI'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              openAppSettings();
            },
            child: const Text('BUKA PENGATURAN'),
          ),
        ],
      ),
    );
  }

  Future<void> _processTranscript(String transcript) async {
    if (transcript.trim().isEmpty) return;

    setState(() => _isProcessing = true);

    // FR-16: the unknown-counter lives in VoiceSessionProvider, OUTSIDE the
    // sheet's State, so ">= 2 consecutive" survives closing and reopening the
    // sheet (two TIDAK_DIKENAL in two separate sessions still escalate).
    final vsp = context.read<VoiceSessionProvider>();

    try {
      final resp = await _api.post('/voice/process', {
        'transcript': transcript,
        'consecutive_unknown': vsp.consecutiveUnknown,
      });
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
          _triggerSOS(
              subtitle:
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
        _triggerSOS(
            subtitle:
                'Perintah suara tidak dapat diproses dua kali berturut-turut. SOS dikirim otomatis.');
      }
    }

    if (mounted) setState(() => _isProcessing = false);
  }

  void _triggerSOS({String? subtitle}) {
    // FR-16: the escalation fired — reset the cross-session streak (the
    // fail-safe served its purpose).
    context.read<VoiceSessionProvider>().registerSosDispatched();
    Navigator.pop(context);
    if (widget.onTriggerSOS != null) {
      widget.onTriggerSOS!(subtitle: subtitle);
    }
  }

  void _triggerYellowAlert(String symptoms) {
    Navigator.pop(context);
    widget.onTriggerYellowAlert?.call(symptoms);
  }

  void _navigateToMedication() {
    // Recognized intent — reset the cross-session streak.
    context.read<VoiceSessionProvider>().registerRecognized();
    Navigator.pop(context);
  }

  @override
  void dispose() {
    _listenTimeoutTimer?.cancel();
    _connectivitySub?.cancel();
    _speech.stop();
    _tts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // FR-16: watched so the warning chip updates while the cross-session
    // counter lives in VoiceSessionProvider (survives sheet reopen).
    final consecutiveUnknown = context.watch<VoiceSessionProvider>().consecutiveUnknown;
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 60,
            height: 4,
            decoration: BoxDecoration(
                color: Colors.grey[300],
                borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 24),
          const Text('Vale Voice',
              style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: ValerionTheme.deepTeal)),
          const SizedBox(height: 8),
          Text(
            _isListening
                ? 'Mendengarkan...'
                : 'Tekan mikrofon dan katakan perintah Anda',
            style:
                const TextStyle(fontSize: 16, color: ValerionTheme.mutedText),
          ),
          if (_isOffline)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: ValerionTheme.coralRed.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.wifi_off, size: 18, color: ValerionTheme.coralRed),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Tidak ada koneksi internet. Vale tidak tersedia — tekan mikrofon untuk SOS.',
                      style: TextStyle(
                          fontSize: 13,
                          color: ValerionTheme.coralRedDark,
                          fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            )
          else if (_speechInitialized &&
              !_speechAvailable &&
              !_permissionPermanentlyDenied)
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: ValerionTheme.warningYellow.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Text(
                'Perintah suara tidak tersedia di perangkat ini. Gunakan tombol SOS untuk keadaan darurat.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 13,
                    color: ValerionTheme.darkText,
                    fontWeight: FontWeight.w500),
              ),
            ),
          if (consecutiveUnknown > 0)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: ValerionTheme.warningYellow.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                'Peringatan: ${2 - consecutiveUnknown} percobaan tersisa sebelum SOS otomatis',
                style: const TextStyle(
                    fontSize: 14,
                    color: ValerionTheme.darkText,
                    fontWeight: FontWeight.w500),
              ),
            ),
          const SizedBox(height: 32),
          GestureDetector(
            onTap: _isProcessing ? null : _onMicPressed,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: _isListening ? 116 : 100,
              height: _isListening ? 116 : 100,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: _isListening
                    ? const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          ValerionTheme.coralRedLight,
                          ValerionTheme.coralRedDark
                        ],
                      )
                    : const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          ValerionTheme.deepTealLight,
                          ValerionTheme.deepTealDark
                        ],
                      ),
                boxShadow: [
                  BoxShadow(
                    color: (_isListening
                            ? ValerionTheme.coralRed
                            : ValerionTheme.deepTeal)
                        .withValues(alpha: 0.3),
                    blurRadius: _isListening ? 24 : 15,
                    spreadRadius: _isListening ? 6 : 3,
                  ),
                ],
              ),
              child: _isProcessing
                  ? const Padding(
                      padding: EdgeInsets.all(28),
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 3),
                    )
                  : Icon(
                      _isListening ? Icons.mic : Icons.mic_none,
                      size: 48,
                      color: Colors.white,
                    ),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'Contoh: "Saya jatuh", "Obat saya", "Saya pusing", "Tolong"',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: ValerionTheme.mutedText),
          ),
          if (_response != null) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _response!.isDARURAT
                    ? ValerionTheme.coralRed.withValues(alpha: 0.1)
                    : _response!.isTIDAK_DIKENAL
                        ? ValerionTheme.warningYellow.withValues(alpha: 0.1)
                        : ValerionTheme.deepTeal.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Intent: ${_response!.intent}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  if (_response!.message.isNotEmpty) Text(_response!.message),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
