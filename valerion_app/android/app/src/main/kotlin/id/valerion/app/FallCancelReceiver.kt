package id.valerion.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * "SAYA BAIK-BAIK SAJA" action on the native fall-alert notification (D9).
 * Only relevant while NativeFallCountdown owns the countdown, i.e. the
 * Flutter engine is gone. If the service is already gone there is nothing to
 * cancel, so just clear the notification.
 */
class FallCancelReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_CANCEL_FALL = "id.valerion.app.ACTION_CANCEL_FALL"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_CANCEL_FALL) return
        val countdown = FallGuardService.nativeCountdown
        if (countdown != null) countdown.cancelByUser()
        else FallGuardService.dismissFallAlert(context)
    }
}
