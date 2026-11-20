package id.valerion.app

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import java.util.concurrent.Executors

/**
 * Monitor service (FR-26, K-01, decision D7): notices that the FallGuard
 * foreground service stopped WITHOUT a logout, tells the Heart Warrior with a
 * persistent notification, and reports it to the backend so the Guardian is
 * alerted. From that moment a fall would go undetected.
 *
 * Two layers, because neither is sufficient alone:
 *  1. [onServiceDestroyedUnexpectedly] — called from FallGuardService.onDestroy.
 *     Best effort, typically within seconds. Android does NOT call onDestroy
 *     when it kills the whole process, hence layer 2.
 *  2. [MonitoringWatchdogReceiver] — an AlarmManager tick every
 *     [CHECK_INTERVAL_MS]: "monitoring is expected, is the service alive?".
 *     This is the worst-case bound (15 minutes, plus Doze deferral).
 *
 * Platform limit (must be stated in the thesis, not treated as a bug): a
 * user "Force stop" cancels the app's alarms and blocks every receiver until
 * the app is opened by hand. No app can report its own force-stop.
 *
 * NOT VERIFIED ON A DEVICE. This file compiles; its behaviour under real
 * process death, Doze and OEM battery managers has not been observed.
 */
object MonitoringWatchdog {
    private const val LOG_TAG = "FallGuard"
    private const val PREFS = "valerion_monitoring"
    private const val KEY_EXPECTED = "monitoring_expected"
    private const val KEY_REPORTED = "stopped_reported"

    private const val CHANNEL_ID = "valerion_monitoring_stopped_channel"
    private const val NOTIFICATION_ID = 1003
    private const val ALARM_REQUEST_CODE = 2601

    /** Worst-case detection bound (D7). */
    const val CHECK_INTERVAL_MS = 15 * 60 * 1000L

    private fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** Monitoring was switched on by the user (Dart called startService). */
    fun onMonitoringRequested(context: Context) {
        prefs(context).edit().putBoolean(KEY_EXPECTED, true).apply()
        schedule(context)
    }

    /** Monitoring was switched off on purpose (logout / stopService). */
    fun onMonitoringStoppedIntentionally(context: Context) {
        prefs(context).edit()
            .putBoolean(KEY_EXPECTED, false)
            .putBoolean(KEY_REPORTED, false)
            .apply()
        cancel(context)
        dismissNotification(context)
    }

    /** The service is up and in the foreground again: the stop is over. */
    fun onServiceRunning(context: Context) {
        prefs(context).edit().putBoolean(KEY_REPORTED, false).apply()
        dismissNotification(context)
        schedule(context)
    }

    /** Layer 1: FallGuardService.onDestroy without a logout. */
    fun onServiceDestroyedUnexpectedly(context: Context) {
        if (!prefs(context).getBoolean(KEY_EXPECTED, false)) return
        Log.w(LOG_TAG, "[FallGuard] monitoring stopped (onDestroy without logout)")
        handleStopped(context.applicationContext, null)
    }

    /**
     * Layer 2: one watchdog tick. Always re-arms the next tick first, so a
     * crash below can never end the chain.
     */
    internal fun onTick(context: Context, pending: BroadcastReceiver.PendingResult?) {
        val p = prefs(context)
        if (!p.getBoolean(KEY_EXPECTED, false)) {
            pending?.finish()
            return // logged out: nothing to watch, and do not re-arm
        }
        schedule(context)
        if (FallGuardService.serviceRunning) {
            pending?.finish()
            return
        }
        Log.w(LOG_TAG, "[FallGuard] monitoring stopped (watchdog: service not running)")
        handleStopped(context.applicationContext, pending)
    }

    /**
     * Shows the Heart Warrior notification and reports to the backend. The
     * report is sent at most once per stop: [KEY_REPORTED] latches after a
     * successful report and is cleared when the service runs again. Without
     * the latch the watchdog would alert the Guardian every 15 minutes for
     * as long as the phone stays in this state. A failed report (offline,
     * expired token) is not latched, so the next tick tries again.
     */
    private fun handleStopped(context: Context, pending: BroadcastReceiver.PendingResult?) {
        showNotification(context)
        if (prefs(context).getBoolean(KEY_REPORTED, false)) {
            pending?.finish()
            return
        }
        // Own thread: the service's executor is already shut down in
        // onDestroy, and network I/O is not allowed on the main thread.
        Executors.newSingleThreadExecutor().execute {
            try {
                if (NativeSosClient.sendMonitoringStopped(context)) {
                    prefs(context).edit().putBoolean(KEY_REPORTED, true).apply()
                }
            } catch (e: Exception) {
                // Best effort — the next watchdog tick retries.
            } finally {
                pending?.finish()
            }
        }
    }

    private fun alarmIntent(context: Context): PendingIntent =
        PendingIntent.getBroadcast(
            context, ALARM_REQUEST_CODE,
            Intent(context, MonitoringWatchdogReceiver::class.java)
                .setAction(MonitoringWatchdogReceiver.ACTION_TICK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

    /**
     * (Re)arms the single next tick. setAndAllowWhileIdle is inexact on
     * purpose: it needs no SCHEDULE_EXACT_ALARM permission and still fires
     * in Doze (deferred, at most about once per 15 minutes per app).
     */
    private fun schedule(context: Context) {
        try {
            val am = ContextCompat.getSystemService(context, AlarmManager::class.java) ?: return
            am.setAndAllowWhileIdle(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + CHECK_INTERVAL_MS,
                alarmIntent(context)
            )
        } catch (e: Exception) {
            Log.w(LOG_TAG, "[FallGuard] watchdog could not be scheduled: ${e.javaClass.simpleName}")
        }
    }

    private fun cancel(context: Context) {
        try {
            ContextCompat.getSystemService(context, AlarmManager::class.java)
                ?.cancel(alarmIntent(context))
        } catch (e: Exception) {
            // Nothing scheduled, or AlarmManager unavailable.
        }
    }

    /**
     * Persistent (ongoing) and quiet (IMPORTANCE_LOW): it must stay visible
     * until monitoring is back, but it must not startle an elderly user —
     * calm wording and one obvious action, opening the app.
     */
    private fun showNotification(context: Context) {
        try {
            val manager = ContextCompat.getSystemService(context, NotificationManager::class.java) ?: return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_ID, "Pemantauan berhenti", NotificationManager.IMPORTANCE_LOW
                    ).apply { description = "Memberi tahu saat deteksi jatuh tidak aktif" }
                )
            }
            val open = PendingIntent.getActivity(
                context, 0,
                Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val notification = NotificationCompat.Builder(context, CHANNEL_ID)
                .setContentTitle("Deteksi jatuh sedang tidak aktif")
                .setContentText("Ketuk untuk membuka Valerion dan mengaktifkannya kembali.")
                // Deliberately does not claim the Guardian was told: the report
                // can fail (offline, expired token) and the text must stay true.
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setOngoing(true)
                .setContentIntent(open)
                .addAction(android.R.drawable.ic_menu_view, "BUKA VALERION", open)
                .build()
            manager.notify(NOTIFICATION_ID, notification)
        } catch (e: Exception) {
            // Notifications blocked or permission revoked: the backend
            // report (Guardian side) is still attempted by the caller.
        }
    }

    private fun dismissNotification(context: Context) {
        try {
            ContextCompat.getSystemService(context, NotificationManager::class.java)
                ?.cancel(NOTIFICATION_ID)
        } catch (e: Exception) {
            // Nothing to dismiss.
        }
    }

    /** After a reboot the OS has dropped every alarm: arm the chain again. */
    internal fun onBootCompleted(context: Context) {
        // No immediate check: the service is not expected to be up within
        // seconds of boot. The first tick, one interval from now, reports it
        // if the app still has not been opened by then.
        if (prefs(context).getBoolean(KEY_EXPECTED, false)) schedule(context)
    }
}

class MonitoringWatchdogReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_TICK = "id.valerion.app.ACTION_MONITORING_WATCHDOG_TICK"
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            // goAsync: the report is a network call that outlives onReceive.
            ACTION_TICK -> MonitoringWatchdog.onTick(context.applicationContext, goAsync())
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED ->
                MonitoringWatchdog.onBootCompleted(context.applicationContext)
        }
    }
}
