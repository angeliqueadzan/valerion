import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Silent Mode disables Vale Voice audio and medication reminder tones.
///
/// It MUST NOT disable the SOS countdown alarm — that is a deliberate safety
/// decision (AGENTS.md <accessibility> / <sos-flow>). Consumers of this
/// provider must never gate the SOS alarm on [isSilentMode].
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
