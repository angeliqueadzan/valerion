package id.valerion.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Debug-only control surface for [FallTraceRecorder] (K-06). Driven from adb,
 * so no tester-facing UI is added to an elderly-facing app:
 *
 *   adb shell am broadcast -n id.valerion.app/.TraceControlReceiver \
 *       -a id.valerion.app.TRACE_START
 *   adb shell am broadcast -n id.valerion.app/.TraceControlReceiver \
 *       -a id.valerion.app.TRACE_MARK_FALL
 *   adb shell am broadcast -n id.valerion.app/.TraceControlReceiver \
 *       -a id.valerion.app.TRACE_STOP
 *
 * Every action is a no-op in a non-debuggable build, so a release APK cannot
 * write traces even though the component exists in the manifest.
 */
class TraceControlReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!FallTraceRecorder.enabled(context)) return
        when (intent.action) {
            ACTION_START -> FallTraceRecorder.start(context.applicationContext)
            ACTION_MARK_FALL -> FallTraceRecorder.markFall()
            ACTION_STOP -> FallTraceRecorder.stop()
            ACTION_STATE -> Log.i("FallTrace", FallTraceRecorder.describe())
            else -> return
        }
    }

    companion object {
        const val ACTION_START = "id.valerion.app.TRACE_START"
        const val ACTION_MARK_FALL = "id.valerion.app.TRACE_MARK_FALL"
        const val ACTION_STOP = "id.valerion.app.TRACE_STOP"
        const val ACTION_STATE = "id.valerion.app.TRACE_STATE"
    }
}
