import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:vibration/vibration.dart';


/// Loud looping fall countdown alarm + vibration.
///
/// Audio goes through the Android ALARM stream (not media/notification), so
/// it fires even when the phone itself is silenced. The app's own Silent Mode
/// does not affect it either (FR-04, FR-16).
/// Vibration runs on a parallel repeating timer; both are best-effort and
/// must never throw into the countdown UI.
class FallAlarmService {
  FallAlarmService._();

  static final AudioPlayer _player = AudioPlayer();
  static Timer? _vibeTimer;
  static bool _started = false;

  static Future<void> start() async {
    if (_started) return;
    _started = true;
    await _playAlarm();
    try {
      if (await Vibration.hasVibrator() == true) {
        _vibeTimer?.cancel();
        await Vibration.vibrate(pattern: [0, 500, 200, 500]);
        _vibeTimer = Timer.periodic(const Duration(seconds: 2), (_) {
          Vibration.vibrate(pattern: [0, 500, 200, 500]);
        });
      }
    } catch (_) {
      // No vibrator (e.g. emulator) — audio alarm alone is fine.
    }
  }

  static Future<void> _playAlarm() async {
    try {
      await _player.setAudioContext(
        AudioContext(
          android: AudioContextAndroid(
            isSpeakerphoneOn: true,
            stayAwake: true,
            contentType: AndroidContentType.sonification,
            usageType: AndroidUsageType.alarm,
            audioFocus: AndroidAudioFocus.gainTransient,
          ),
        ),
      );
      await _player.setReleaseMode(ReleaseMode.loop);
      await _player.setVolume(1.0);
      await _player.play(AssetSource('audio/fall_alarm.wav'));
    } catch (_) {
      // A missing/broken asset must not break the countdown overlay.
    }
  }

  static Future<void> stop() async {
    _started = false;
    _vibeTimer?.cancel();
    _vibeTimer = null;
    try {
      await _player.stop();
    } catch (_) {}
  }
}
