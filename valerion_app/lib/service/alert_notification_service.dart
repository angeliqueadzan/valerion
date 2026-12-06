import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Remembers which FCM events were already shown, so a redelivered message is
/// not displayed twice.
///
/// FCM delivery is at-least-once: the same message can arrive again after a
/// reconnect or a token refresh. For a Red Alert a repeat is noise, for a
/// Yellow Alert it is a false second symptom report. Bounded on purpose — a
/// Guardian device runs for days, so this must not grow without limit.
class EventDeduper {
  EventDeduper({this.maxEntries = 100}) : assert(maxEntries > 0);

  final int maxEntries;
  final _seen = <String>{};

  /// True the first time [eventId] is seen, false for a repeat.
  ///
  /// An empty id is always allowed through: a message without an envelope
  /// predates S-06, and suppressing it would hide a real alert.
  bool firstSighting(String eventId) {
    if (eventId.isEmpty) return true;
    if (!_seen.add(eventId)) return false;
    if (_seen.length > maxEntries) _seen.remove(_seen.first);
    return true;
  }

  void clear() => _seen.clear();

  @visibleForTesting
  int get length => _seen.length;
}

/// Renders an FCM alert that arrives while the app is in the foreground.
///
/// Android only auto-displays a message when the app is backgrounded or
/// killed. In the foreground the SDK hands it to `onMessage` and the app must
/// post it itself; without this a Guardian looking at the app would see
/// nothing at all — the same silent failure that made Yellow Alert invisible.
///
/// Channels are the ones [NotificationChannels] creates natively
/// (`valerion_alerts_v2`, `valerion_yellow`); their immutable settings
/// (alarm sound, no sound for yellow) therefore win over anything set here.
class AlertNotificationService {
  AlertNotificationService._();

  static final _plugin = FlutterLocalNotificationsPlugin();
  static final _dedup = EventDeduper();
  static bool _initialized = false;

  static const _alertsChannel = 'valerion_alerts_v2';
  static const _yellowChannel = 'valerion_yellow';
  static const _infoChannel = 'valerion_info';

  /// True for the calm status notices the backend sends with the `info`
  /// priority. Anything else keeps its alert behaviour.
  @visibleForTesting
  static bool isInfoType(String? type) =>
      type == 'hw_logged_out' || type == 'hw_location_off';

  /// Data pushes that only tell this device to re-sync. They are never shown:
  /// ValerionMessagingService has already acted on them natively, and their
  /// empty title/body would otherwise land on the emergency alarm channel.
  static const _silentSyncTypes = {'medication_schedule_changed'};

  @visibleForTesting
  static EventDeduper get deduper => _dedup;

  static Future<bool> _ensureInitialized() async {
    if (_initialized) return true;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
      _initialized = true;
    } catch (e) {
      debugPrint('[FCM] local notification init failed: $e');
    }
    return _initialized;
  }

  static Future<void> showForMessage(RemoteMessage message) async {
    final data = message.data;
    if (_silentSyncTypes.contains(data['type'])) return;
    final eventId = (data['event_id'] ?? message.messageId ?? '').toString();
    if (!_dedup.firstSighting(eventId)) {
      debugPrint('[FCM] duplicate event ignored: $eventId');
      return;
    }

    // title/body live in data (S-06 envelope) so a data-only message can still
    // be rendered; the notification block is the fallback for older senders.
    final title = (data['title'] ??
            message.notification?.title ??
            'Peringatan Valerion')
        .toString();
    final body =
        (data['body'] ?? message.notification?.body ?? '').toString();
    final isYellow = data['type'] == 'yellow_alert';
    // "Good to know" notices (patient logged out / turned location off) must
    // not use the alarm channel: they get the calm info channel instead.
    final isInfo = isInfoType(data['type']);

    final NotificationDetails details;
    if (isInfo) {
      details = const NotificationDetails(
        android: AndroidNotificationDetails(
          _infoChannel,
          'Info Heart Warrior',
          channelDescription:
              'Pemberitahuan status, mis. Heart Warrior keluar atau mematikan lokasi.',
          importance: Importance.defaultImportance,
          priority: Priority.defaultPriority,
          enableVibration: false,
          category: AndroidNotificationCategory.status,
        ),
      );
    } else {
      details = NotificationDetails(
        android: AndroidNotificationDetails(
          isYellow ? _yellowChannel : _alertsChannel,
          isYellow ? 'Yellow Alert' : 'Peringatan Darurat',
          channelDescription: isYellow
              ? 'Gejala pra-sinkop dari Heart Warrior (tanpa suara).'
              : 'SOS, deteksi jatuh, dan peringatan dari Heart Warrior Anda.',
          importance:
              isYellow ? Importance.defaultImportance : Importance.max,
          priority: isYellow ? Priority.defaultPriority : Priority.max,
          playSound: !isYellow,
          enableVibration: !isYellow,
          category: isYellow
              ? AndroidNotificationCategory.reminder
              : AndroidNotificationCategory.alarm,
          visibility: NotificationVisibility.public,
        ),
      );
    }

    if (!await _ensureInitialized()) return;
    try {
      await _plugin.show(
        id: eventId.hashCode & 0x7fffffff,
        title: title,
        body: body,
        notificationDetails: details,
      );
    } catch (e) {
      // A failed foreground render must not crash the app; the alert is still
      // in the backend and the inbox feed.
      debugPrint('[FCM] foreground notification failed: $e');
    }
  }
}
