/// Evaluation tool, not part of the app: records the speech-to-text output of
/// the 100 Vale Voice test phrases. It never calls the backend, so no SOS or
/// notification can be sent. Build with `-t lib/eval_stt/main.dart`.
///
/// The recogniser is configured like voice_button.dart (same plugin, locale,
/// listen mode and 10 s limit). The recognised text is not shown on screen so
/// that a result cannot influence whether a phrase is repeated. Every attempt
/// is appended to a log; nothing is overwritten.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import 'phrases.g.dart';

void main() => runApp(const MaterialApp(home: CapturePage()));

class CapturePage extends StatefulWidget {
  const CapturePage({super.key});

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> {
  /// App cache directory; pulled with `adb shell run-as`.
  final File _log = File('${Directory.systemTemp.path}/stt_capture.jsonl');
  final stt.SpeechToText _speech = stt.SpeechToText();

  /// Number of attempts per id, and ids whose latest attempt counts.
  final Map<String, int> _attempts = {};
  final Set<String> _done = {};

  bool _ready = false;
  bool _listening = false;
  String? _activeId;
  String? _lastId;
  String _message = 'Menyiapkan mikrofon...';
  Timer? _limit;
  Timer? _grace;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (_log.existsSync()) {
      for (final line in _log.readAsLinesSync()) {
        final e = jsonDecode(line) as Map<String, dynamic>;
        final id = e['id'] as String;
        if (e['event'] == 'attempt') {
          _attempts[id] = e['attempt'] as int;
          _done.add(id);
          _lastId = id;
        } else if (e['event'] == 'void') {
          _done.remove(id);
        }
      }
    }
    await Permission.microphone.request();
    final ok = await _speech.initialize(
      onError: (e) => _finish(e.errorMsg, ''),
      onStatus: (s) {
        // A final result normally arrives around "done"; if none does, the
        // attempt is recorded as such instead of hanging.
        if (s == 'done') {
          _grace?.cancel();
          _grace = Timer(const Duration(seconds: 3),
              () => _finish('no_final_result', ''));
        }
      },
    );
    if (!mounted) return;
    setState(() {
      _ready = ok;
      _message = ok ? 'Siap' : 'Pengenal suara tidak tersedia';
    });
  }

  int get _index => phrases.indexWhere((p) => !_done.contains(p.$1));

  void _write(Map<String, Object> entry) {
    _log.writeAsStringSync(
      '${jsonEncode({
            ...entry,
            'epoch_ms': DateTime.now().millisecondsSinceEpoch,
            'dataset_sha256': datasetSha256,
          })}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  Future<void> _listen() async {
    final i = _index;
    if (!_ready || _listening || i < 0) return;
    // A late "done" of the previous attempt must not end this one.
    _grace?.cancel();
    _activeId = phrases[i].$1;
    setState(() {
      _listening = true;
      _message = 'Silakan baca...';
    });
    _limit = Timer(const Duration(seconds: 10), _speech.stop);
    await _speech.listen(
      localeId: 'id-ID',
      listenOptions:
          stt.SpeechListenOptions(listenMode: stt.ListenMode.confirmation),
      onResult: (r) {
        if (r.finalResult) {
          final text = r.recognizedWords.trim();
          _finish(text.isEmpty ? 'empty_result' : 'ok', text);
        }
      },
    );
  }

  /// Records one attempt exactly once; later callbacks for it are ignored.
  void _finish(String status, String transcript) {
    final id = _activeId;
    if (id == null) return;
    _activeId = null;
    _limit?.cancel();
    _grace?.cancel();
    final attempt = (_attempts[id] ?? 0) + 1;
    _write({
      'event': 'attempt',
      'id': id,
      'attempt': attempt,
      'status': status,
      'transcript': transcript,
    });
    if (!mounted) return;
    setState(() {
      _attempts[id] = attempt;
      _done.add(id);
      _lastId = id;
      _listening = false;
      _message = status == 'ok' ? '$id tersimpan' : '$id tersimpan: $status';
    });
  }

  Future<void> _voidLast() async {
    final id = _lastId;
    if (id == null || _listening || !_done.contains(id)) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('Ulangi $id karena gangguan?'),
        children: [
          for (final r in const [
            'suara berisik',
            'mulai bicara sebelum mikrofon siap',
            'salah membaca kalimat',
            'gangguan lain (notifikasi, panggilan)',
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, r),
              child: Text(r, style: const TextStyle(fontSize: 20)),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c),
            child: const Text('BATAL', style: TextStyle(fontSize: 20)),
          ),
        ],
      ),
    );
    if (reason == null || !mounted) return;
    _write({'event': 'void', 'id': id, 'reason': reason});
    setState(() {
      _done.remove(id);
      _message = '$id akan diulang';
    });
  }

  @override
  void dispose() {
    _limit?.cancel();
    _grace?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final i = _index;
    return Scaffold(
      appBar: AppBar(title: Text('Rekam STT ${_done.length}/${phrases.length}')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (i < 0)
                const Text('Selesai. Semua frasa sudah direkam.',
                    style: TextStyle(fontSize: 28))
              else ...[
                Text(phrases[i].$1, style: const TextStyle(fontSize: 18)),
                const SizedBox(height: 16),
                Text(phrases[i].$2,
                    style: const TextStyle(
                        fontSize: 32, fontWeight: FontWeight.w700)),
              ],
              const Spacer(),
              Text(_message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 20)),
              const SizedBox(height: 16),
              SizedBox(
                height: 96,
                child: FilledButton(
                  onPressed: _ready && !_listening && i >= 0 ? _listen : null,
                  child: Text(_listening ? 'MENDENGARKAN' : 'REKAM',
                      style: const TextStyle(fontSize: 28)),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed:
                    !_listening && _done.contains(_lastId) ? _voidLast : null,
                child: const Text('Ulangi yang terakhir (ada gangguan)'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
