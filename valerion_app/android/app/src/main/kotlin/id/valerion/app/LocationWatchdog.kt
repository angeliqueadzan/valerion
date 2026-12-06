package id.valerion.app

import android.app.Application
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.location.LocationManager
import android.os.Build
import android.util.Log

/**
 * Tells the Guardian, calmly, when the Heart Warrior switches the phone's
 * location off. Without location the Guardian's map shows a stale position, so
 * they should know why.
 *
 * Registered once from [ValerionApp.onCreate] and not from an Activity or the
 * foreground service: the system broadcast must still be heard while the app is
 * off screen, and the FallGuard service (which restarts the process when it is
 * killed) brings this back with it. Only the on -> off TRANSITION is reported,
 * with a minimum gap between reports so a toggled switch cannot spam anyone.
 *
 * Does nothing without stored credentials, so a Guardian's phone, or a Heart
 * Warrior who has logged out, never calls the API.
 */
object LocationWatchdog {
    private const val TAG = "LocationWatchdog"
    private const val MIN_REPORT_GAP_MS = 10 * 60 * 1000L
    private const val MODE_CHANGED = "android.location.MODE_CHANGED"

    @Volatile private var registered = false
    @Volatile private var lastEnabled: Boolean? = null
    @Volatile private var lastReportAt = 0L

    fun register(app: Application) {
        if (registered) return
        registered = true
        lastEnabled = isLocationOn(app)

        val filter = IntentFilter(LocationManager.PROVIDERS_CHANGED_ACTION).apply {
            addAction(MODE_CHANGED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            app.registerReceiver(receiver, filter)
        }
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val now = isLocationOn(context)
            val before = lastEnabled
            lastEnabled = now
            Log.d(TAG, "location broadcast: before=$before now=$now")
            // Only on -> off, and not more often than the minimum gap.
            if (before != true || now) return
            val clock = System.currentTimeMillis()
            if (clock - lastReportAt < MIN_REPORT_GAP_MS) {
                Log.d(TAG, "location off: suppressed (reported recently)")
                return
            }
            lastReportAt = clock

            val pending = goAsync()
            val appContext = context.applicationContext
            Thread {
                try {
                    val sent = NativeSosClient.sendStatusNotice(appContext, "location_off")
                    Log.d(TAG, "location off: notice sent=$sent")
                } finally {
                    pending.finish()
                }
            }.start()
        }
    }

    private fun isLocationOn(context: Context): Boolean {
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
            ?: return true
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            lm.isLocationEnabled
        } else {
            lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
        }
    }
}
