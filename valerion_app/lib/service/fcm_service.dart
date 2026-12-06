import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'alert_notification_service.dart';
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
  logNfr02Received(message, 'background');
}

/// NFR-02 measurement marker (K-09): t1 = the moment this device's FCM
/// handler receives a message. Parsed by tools/nfr02_latency.dart.
///
/// Only the message `type` and two timestamps are logged — never the title,
/// body, patient name or coordinates. `sent_ms` is FCM's own send time and
/// lets the analysis split "backend -> FCM" from "FCM -> device".
///
/// Caveat to state with any result: this is when the HANDLER runs, which is
/// a proxy for "notification visible to the Guardian", not a measurement of
/// the notification being drawn.
void logNfr02Received(RemoteMessage message, String appState) {
  debugPrint('[NFR02] t1_fcm_received '
      'epoch_ms=${DateTime.now().millisecondsSinceEpoch} '
      'type=${message.data['type'] ?? 'unknown'} '
      'sent_ms=${message.sentTime?.millisecondsSinceEpoch ?? 0} '
      'state=$appState');
}

/// Wires this device into FCM: permission, token registration (and
/// re-registration on rotation), and a minimal foreground handler. Backend
/// endpoint (POST /emergency/fcm-token) and dispatch (NotificationService)
/// already existed before this — this class is the missing client half
/// (docs/FCM_STATUS.md diperbarui 2026-11-15: klien FCM ada di sini; dokumen
/// lama menyatakan belum ada — lihat riwayat di dokumen tersebut).
class FcmService {
  final ApiService _api;
  FcmService(this._api);

  /// S-6: in-app listener for a foreground FCM alert, registered by the
  /// Guardian dashboard so the Red-Alert first-aid panel appears without
  /// waiting for the next poll cycle. Static (same pattern as
  /// ApiService.onUnauthorized) because the dashboard has no handle on the
  /// FcmService instance created in initState's post-frame callback. The
  /// dashboard unregisters in dispose.
  static void Function(Map<String, String> data)? onAlertData;

  /// Fires when a foreground `medication_schedule_changed` data push arrives so
  /// the Heart Warrior's watcher refreshes schedules without waiting for the
  /// next 30 s poll.
  static final _scheduleChangedController = StreamController<void>.broadcast();
  static Stream<void> get onMedicationScheduleChanged =>
      _scheduleChangedController.stream;

  /// Single dispatch for a foreground alert: render the local notification
  /// (S-06) and notify in-app listeners (S-06 refresh). Static and
  /// side-effect-free besides those two, so it is unit-testable without
  /// Firebase init — showForMessage guards its plugin calls internally.
  static void dispatchForegroundAlert(RemoteMessage message) {
    if (message.data['type'] == 'medication_schedule_changed') {
      _scheduleChangedController.add(null);
    }
    unawaited(AlertNotificationService.showForMessage(message));
    final cb = onAlertData;
    if (cb != null) {
      cb(message.data.map((k, v) => MapEntry(k, v?.toString() ?? '')));
    }
  }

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
      logNfr02Received(message, 'foreground');
      // Android does NOT auto-display a foreground message; without this the
      // Guardian staring at the app would see nothing (S-06). Dedup lives in
      // the service, since FCM delivery is at-least-once.
      dispatchForegroundAlert(message);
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
