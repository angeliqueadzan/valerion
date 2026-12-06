import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Silent Mode disables Vale Voice audio and medication reminder tones only.
/// The fall countdown alarm and the SOS are unaffected (FR-04, FR-16): an HW
/// who does not notice a vibration would miss the cancel window.
///
/// Native (MedReminder.kt) reads the same flag straight from the plugin's
/// store ("FlutterSharedPreferences", key "flutter." + [_kKey]), so it applies
/// while the Flutter engine is gone too.
class SilentModeProvider extends ChangeNotifier {
  static const _kKey = 'valerion.silentMode';

  bool _isSilentMode = false;
  bool get isSilentMode => _isSilentMode;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _isSilentMode = prefs.getBool(_kKey) ?? false;
    notifyListeners();
  }

  Future<void> toggle() => setSilentMode(!_isSilentMode);

  Future<void> setSilentMode(bool value) async {
    _isSilentMode = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kKey, value);
  }
}
