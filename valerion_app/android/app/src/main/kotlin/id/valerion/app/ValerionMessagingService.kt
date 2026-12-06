package id.valerion.app

import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService

/**
 * The firebase_messaging plugin's service plus one native case: a
 * "medication_schedule_changed" data push (sent by the backend after a
 * Guardian edits a schedule) re-syncs the reminder alarms right here, so a
 * new schedule is armed without the HW opening the app. Everything else, and
 * this message too, still goes to the plugin (Dart handlers, NFR-02 markers).
 */
class ValerionMessagingService : FlutterFirebaseMessagingService() {
    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        if (remoteMessage.data["type"] == "medication_schedule_changed") {
            // FCM gives onMessageReceived ~20 s on a background thread: a
            // blocking 10 s-timeout fetch fits, no extra worker needed.
            val list = MedReminderClient.fetchSchedules(applicationContext)
            if (list != null) MedReminderScheduler.sync(applicationContext, list)
            else android.util.Log.w("MedReminder", "push re-sync failed; next app open re-syncs")
        }
        super.onMessageReceived(remoteMessage)
    }
}
