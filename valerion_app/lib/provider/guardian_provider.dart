import 'package:flutter/foundation.dart';

import '../model/heart_warrior_summary.dart';
import '../service/api_service.dart';

/// Backend cap on linked HWs per Guardian — mirrors
/// MaxHeartWarriorsPerGuardian in backend/internal/service/pairing_service.go.
const int maxHeartWarriorsPerGuardian = 3;

/// Holds the calling Guardian's linked-HW list and which one is currently
/// selected in the dashboard. A Guardian may have more than one linked HW, so
/// every Guardian-facing screen reads [selectedHeartWarriorId] from here
/// instead of assuming a single HW.
class GuardianProvider extends ChangeNotifier {
  final ApiService _api = ApiService();

  List<HeartWarriorSummary> _heartWarriors = [];
  String? _selectedId;
  bool _loading = false;
  String? _error;

  List<HeartWarriorSummary> get heartWarriors => _heartWarriors;
  String? get selectedHeartWarriorId => _selectedId;
  bool get loading => _loading;
  String? get error => _error;

  HeartWarriorSummary? get selected {
    for (final h in _heartWarriors) {
      if (h.heartWarriorId == _selectedId) return h;
    }
    return _heartWarriors.isNotEmpty ? _heartWarriors.first : null;
  }

  /// GET /guardian/heart-warriors. Keeps the previous selection if it's still
  /// in the refreshed list; otherwise falls back to the first HW.
  Future<void> fetchHeartWarriors() async {
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final resp = await _api.get('/guardian/heart-warriors');
      final list = resp['data'] as List? ?? [];
      _heartWarriors = list
          .map((e) => HeartWarriorSummary.fromJson(e as Map<String, dynamic>))
          .toList();
      if (_selectedId == null ||
          !_heartWarriors.any((h) => h.heartWarriorId == _selectedId)) {
        _selectedId =
            _heartWarriors.isNotEmpty ? _heartWarriors.first.heartWarriorId : null;
      }
    } on ApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = 'Gagal memuat daftar Heart Warrior.';
    }
    _loading = false;
    notifyListeners();
  }

  void selectHeartWarrior(String heartWarriorId) {
    if (_selectedId == heartWarriorId) return;
    _selectedId = heartWarriorId;
    notifyListeners();
  }
}
