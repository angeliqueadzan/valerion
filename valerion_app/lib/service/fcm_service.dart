import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'api_service.dart';

/// Background message handler. Must be a top-level function (firebase_messaging
/// requirement — it runs in a separate execution context when the app is not
/// in the foreground). MVP scope: no-op/log only — the UI re-fetches its own
/// state normally when the app is opened, no deep-link/navigation handling
/// here yet (see reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md,
/// FCM wiring item, for the narrower-scope rationale).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  debugPrint('[FCM] background message: ${message.messageId}');
}

/// Wires this device into FCM: permission, token registration (and
/// re-registration on rotation), and a minimal foreground handler. Backend
/// endpoint (POST /emergency/fcm-token) and dispatch (NotificationService)
/// already existed before this — this class is the missing client half
/// (docs/FCM_STATUS.md: "Aplikasi Flutter belum ada kode FCM sama sekali").
class FcmService {
  final ApiService _api;
  FcmService(this._api);

  /// Call once per login (HW or Guardian — the backend already decides who
  /// actually needs a push per alert type, so registering unconditionally
  /// for both roles is harmless and simpler than role-gating here).
  Future<void> initialize() async {
    try {
      await FirebaseMessaging.instance.requestPermission();
    } catch (e) {
      // Permission prompt failing must never block app startup.
      debugPrint('[FCM] requestPermission failed: $e');
    }

    await _registerToken();
    FirebaseMessaging.instance.onTokenRefresh.listen((_) => _registerToken());

    FirebaseMessaging.onMessage.listen((message) {
      // Foreground banner is intentionally minimal for MVP — just log; a
      // richer in-app banner/snackbar can be layered on by whichever screen
      // owns the BuildContext at the time, which this service does not have.
      debugPrint(
          '[FCM] foreground message: ${message.notification?.title} / ${message.notification?.body}');
    });
  }

  Future<void> _registerToken() async {
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token == null) return;
      await _api.post('/emergency/fcm-token', {'token': token});
    } catch (e) {
      // Best-effort: a failed registration must not crash the app — the
      // next onTokenRefresh or next login retries.
      debugPrint('[FCM] token registration failed: $e');
    }
  }
}
