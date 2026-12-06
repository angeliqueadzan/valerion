package id.valerion.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build

/**
 * Notification channels the app must own before anything posts to them.
 *
 * FCM never creates a channel: when the one named in the message is missing,
 * Android posts to a fallback channel (default importance, no heads-up) or drops
 * the push, while the backend still reports it as delivered. A Guardian would
 * then miss a Red Alert that every log says was sent.
 *
 * [ALERTS] carries a `_v2` suffix on purpose. An Android channel is immutable
 * once created, so on a device where FCM previously auto-created
 * `valerion_alerts` with default importance, re-creating it under the same ID
 * cannot raise it. The new ID guarantees the HIGH settings apply. The old
 * channel is left in place for notifications already posted under it.
 *
 * Created from [ValerionApp.onCreate], not from an Activity: a push can start
 * the process with no Activity at all (app killed by the OS), and the channel
 * has to exist before that push is displayed.
 */
object NotificationChannels {
    const val ALERTS = "valerion_alerts_v2"
    const val YELLOW = "valerion_yellow"
    const val INFO = "valerion_info"

    fun ensureDefaults(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return

        // Each channel is checked on its own: an alerts channel created by an
        // older build must not prevent the yellow channel from being created.
        createAlerts(manager)
        createYellow(manager)
        createInfo(manager)
    }

    // "Good to know" pushes for the Guardian (the patient logged out or turned
    // location off): visible in the shade with the ordinary notification
    // sound, never the SOS alarm and never a heads-up.
    private fun createInfo(manager: NotificationManager) {
        if (manager.getNotificationChannel(INFO) != null) return
        val channel = NotificationChannel(
            INFO,
            "Info Heart Warrior",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "Pemberitahuan status, mis. Heart Warrior keluar atau mematikan lokasi."
            enableVibration(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun createAlerts(manager: NotificationManager) {
        if (manager.getNotificationChannel(ALERTS) != null) return
        val channel = NotificationChannel(
            ALERTS,
            "Peringatan Darurat",
            NotificationManager.IMPORTANCE_HIGH
        ).apply {
            description = "SOS, deteksi jatuh, dan peringatan dari Heart Warrior Anda."
            setSound(
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
            )
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 500, 250, 500)
            enableLights(true)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setShowBadge(true)
        }
        manager.createNotificationChannel(channel)
    }

    // FR-07: a Yellow Alert must be SEEN but not heard. IMPORTANCE_DEFAULT
    // still shows in the shade; do not lower it to LOW, which hides it.
    private fun createYellow(manager: NotificationManager) {
        if (manager.getNotificationChannel(YELLOW) != null) return
        val channel = NotificationChannel(
            YELLOW,
            "Yellow Alert",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "Gejala pra-sinkop dari Heart Warrior (tanpa suara)."
            setSound(null, null)
            enableVibration(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannel(channel)
    }
}
