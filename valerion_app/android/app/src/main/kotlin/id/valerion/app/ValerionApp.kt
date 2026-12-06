package id.valerion.app

import android.app.Application

/**
 * Process-wide startup hook. Android instantiates this for every process start,
 * including a push-only wake-up with no Activity (see [NotificationChannels]).
 */
class ValerionApp : Application() {
    override fun onCreate() {
        super.onCreate()
        NotificationChannels.ensureDefaults(this)
        LocationWatchdog.register(this)
    }
}
