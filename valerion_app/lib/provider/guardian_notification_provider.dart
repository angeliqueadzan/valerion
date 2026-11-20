import 'package:flutter/foundation.dart';

import '../model/guardian_notification.dart';
import '../service/api_service.dart';

/// FR-08 inbox state — single source of truth shared by the notification tab
/// and the dashboard unread badge (item 2): mark-read from the tab flows back
/// to the badge without a refetch, and tab-select refreshes hit this one
/// provider instead of a screen-local copy going stale.
class GuardianNotificationProvider extends ChangeNotifier {
  // Injectable for tests; production uses the shared default instance.
  final ApiService _api;
  GuardianNotificationProvider({ApiService? api}) : _api = api ?? ApiService();

  List<GuardianNotification> _data = [];
  List<DerivedMissedDose> _derived = [];
  int _unreadCount = 0;
  bool _loading = false;
  String? _error;

  List<GuardianNotification> get data => _data;
  List<DerivedMissedDose> get derived => _derived;

  /// Server-side unread count of STORED events only — derived missed doses
  /// never raise the badge (FR-08 / decision D3).
  int get unreadCount => _unreadCount;
  bool get loading => _loading;
  String? get error => _error;

  Future<void> load() async {
    // Fix 2 (self-review finding #2): single-flight. The dashboard initState
    // and the inbox screen initState both call load() on the same first
    // frame; without this guard that is two identical GETs. A call arriving
    // while a load is in flight simply waits for its result via the shared
    // state change.
    if (_loading) return;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final feed =
          GuardianNotificationFeed.fromJson(await _api.get('/guardian/notifications'));
      _data = feed.data;
      _derived = feed.derived;
      _unreadCount = feed.unreadCount;
    } catch (_) {
      _error = 'Gagal memuat notifikasi.';
    }
    _loading = false;
    notifyListeners();
  }

  Future<void> markRead(GuardianNotification n) async {
    if (!n.isUnread) return;
    final i = _data.indexOf(n);
    if (i == -1) return;
    _data[i] = _withReadAt(n);
    if (_unreadCount > 0) _unreadCount--;
    notifyListeners();
    try {
      await _api.patch('/guardian/notifications/${n.id}/read');
    } catch (_) {
      // Optimistic update stays; a failed PATCH resurfaces on the next load
      // (same behaviour as the previous screen-local version, item 2 audit M-3).
    }
  }

  Future<void> markAllRead() async {
    _data = [for (final n in _data) n.isUnread ? _withReadAt(n) : n];
    _unreadCount = 0;
    notifyListeners();
    try {
      await _api.patch('/guardian/notifications/read-all');
    } catch (_) {}
  }

  GuardianNotification _withReadAt(GuardianNotification n) =>
      GuardianNotification(
        id: n.id,
        type: n.type,
        title: n.title,
        detail: n.detail,
        createdAt: n.createdAt,
        readAt: DateTime.now(),
      );
}
