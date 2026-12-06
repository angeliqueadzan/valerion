package id.valerion.app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.util.TypedValue
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import java.lang.ref.WeakReference
import kotlin.math.ceil

/**
 * Native full-screen fall countdown shown whenever the app itself is NOT in
 * the foreground: home screen, another app, lock screen, screen off, or the
 * Flutter engine gone (D9).
 *
 * Why native instead of bringing MainActivity forward:
 *  - Android only fires a full-screen intent while the screen is off or the
 *    keyguard is showing. With the phone unlocked and in use it is demoted to
 *    a heads-up notification (observed on the A26, 2026-11-27, test A). The
 *    only way to put a screen up there is a background activity start, which
 *    Android 10+ allows when the user granted "Display over other apps"
 *    (SYSTEM_ALERT_WINDOW).
 *  - MainActivity is the whole Flutter app: bringing it forward shows its
 *    last frame (beranda) before the overlay frame, and on a cold engine the
 *    Dart side must boot and adopt the countdown first. This activity has a
 *    red window background and no Flutter, so its first frame is the alert.
 *
 * It owns no countdown state. The owner is either NativeFallCountdown (engine
 * gone) or the Dart FallGuardProvider; [FallAlertActions] routes the two
 * buttons to whichever owns it, and the owner closes this screen through
 * FallGuardService.dismissFallAlert() on cancel / SOS sent.
 */
class FallAlertActivity : Activity() {
    companion object {
        private const val EXTRA_DEADLINE_ELAPSED_MS = "deadline_elapsed_ms"
        private const val COLOR_CORAL_DEEP = 0xFFC73E3E.toInt() // ValerionTheme.refCoralDeep

        private var current: WeakReference<FallAlertActivity>? = null

        fun intent(context: Context, remainingSeconds: Int): Intent =
            Intent(context, FallAlertActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(
                    EXTRA_DEADLINE_ELAPSED_MS,
                    SystemClock.elapsedRealtime() + remainingSeconds * 1000L
                )
            }

        /**
         * Brings the screen up immediately when the app is not in front.
         * Needs "Display over other apps" for the unlocked case; without it
         * the full-screen intent still covers lock screen / screen off.
         * Returns whether a start was attempted.
         */
        fun launchIfBackground(context: Context, remainingSeconds: Int): Boolean {
            if (MainActivity.inForeground) return false // Flutter overlay is already visible
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
                !Settings.canDrawOverlays(context)
            ) return false
            return try {
                context.startActivity(intent(context, remainingSeconds))
                true
            } catch (e: Exception) {
                android.util.Log.w("FallGuard", "fall alert activity start failed: ${e.javaClass.simpleName}")
                false
            }
        }

        /** Called from FallGuardService.dismissFallAlert(): the owner is done. */
        fun finishIfShowing() {
            current?.get()?.let { if (!it.isFinishing) it.finish() }
            current = null
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var deadlineElapsedMs = 0L
    private var sending = false

    private lateinit var status: TextView
    private lateinit var cancelButton: Button
    private lateinit var sendButton: Button

    private val tick = object : Runnable {
        override fun run() {
            render()
            handler.postDelayed(this, 250)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        current = WeakReference(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        setContentView(buildLayout())
        readDeadline(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readDeadline(intent)
    }

    override fun onResume() {
        super.onResume()
        handler.post(tick)
    }

    override fun onPause() {
        handler.removeCallbacks(tick)
        super.onPause()
    }

    override fun onDestroy() {
        if (current?.get() === this) current = null
        super.onDestroy()
    }

    // Back must not silently hide an active emergency screen; the two
    // buttons are the only ways out (Home still works, the alarm keeps going).
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {}

    private fun readDeadline(intent: Intent?) {
        val d = intent?.getLongExtra(EXTRA_DEADLINE_ELAPSED_MS, 0L) ?: 0L
        if (d > 0L) {
            deadlineElapsedMs = d
            sending = false
        }
        render()
    }

    private fun render() {
        val remainingMs = deadlineElapsedMs - SystemClock.elapsedRealtime()
        val seconds = ceil(remainingMs / 1000.0).toInt().coerceAtLeast(0)
        val dispatched = sending || seconds == 0
        status.text = if (dispatched) "Mengirim SOS ke Guardian..." else "Mengirim SOS dalam $seconds detik"
        cancelButton.isEnabled = !dispatched
        cancelButton.text = if (dispatched) "SOS SEDANG TERKIRIM" else "SAYA BAIK-BAIK SAJA"
        cancelButton.alpha = if (dispatched) 0.5f else 1f
        sendButton.isEnabled = !dispatched
        sendButton.alpha = if (dispatched) 0.5f else 1f
    }

    private fun onCancelTapped() {
        FallAlertActions.cancel(this) { accepted ->
            // accepted: the owner calls dismissFallAlert(), which finishes us.
            // Not accepted: the SOS was already going out (F2).
            if (!accepted) {
                sending = true
                render()
            }
        }
    }

    private fun onSendNowTapped() {
        sending = true
        render()
        FallAlertActions.sendNow(this)
    }

    private fun sp(v: Float) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, v, resources.displayMetrics)
    private fun dp(v: Int) = TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

    // Mirrors fall_countdown_overlay.dart: same texts, NFR-04 sizes (>= 28 sp
    // for emergency text and actions), same coral-deep background.
    private fun buildLayout(): LinearLayout {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(COLOR_CORAL_DEEP)
            setPadding(dp(24), dp(24), dp(24), dp(24))
        }
        val icon = TextView(this).apply {
            text = "⚠"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 72f)
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(0x2EFFFFFF)
            }
            importantForAccessibility = TextView.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        root.addView(icon, LinearLayout.LayoutParams(dp(156), dp(156)))

        val title = TextView(this).apply {
            text = "TERDETEKSI JATUH"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 34f)
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
        }
        root.addView(title, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(24) })

        status = TextView(this).apply {
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 28f)
            gravity = Gravity.CENTER
        }
        root.addView(status, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })

        cancelButton = Button(this).apply {
            setTextColor(COLOR_CORAL_DEEP)
            setTextSize(TypedValue.COMPLEX_UNIT_PX, sp(28f))
            setTypeface(typeface, Typeface.BOLD)
            isAllCaps = false
            background = GradientDrawable().apply {
                cornerRadius = dp(16).toFloat()
                setColor(Color.WHITE)
            }
            setPadding(dp(12), dp(22), dp(12), dp(22))
            setOnClickListener { onCancelTapped() }
        }
        root.addView(cancelButton, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(40) })

        sendButton = Button(this).apply {
            text = "KIRIM SOS SEKARANG"
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_PX, sp(28f))
            isAllCaps = false
            background = GradientDrawable().apply {
                cornerRadius = dp(16).toFloat()
                setColor(Color.TRANSPARENT)
                setStroke(dp(2), Color.WHITE)
            }
            setPadding(dp(12), dp(20), dp(12), dp(20))
            setOnClickListener { onSendNowTapped() }
        }
        root.addView(sendButton, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(12) })
        return root
    }
}

/**
 * Routes the native alert's buttons to the single countdown owner:
 * NativeFallCountdown while it is active (engine gone), otherwise the Dart
 * FallGuardProvider over the `valerion/fall_guard` channel.
 */
object FallAlertActions {
    private const val CHANNEL = "valerion/fall_guard"

    fun cancel(context: Context, done: (accepted: Boolean) -> Unit) {
        val native = FallGuardService.nativeCountdown
        if (native != null && native.isActive()) {
            done(native.cancelByUser())
            return
        }
        val engine = FallGuardService.flutterEngine
        if (engine == null) {
            // No owner left (countdown already over): just clear the screen.
            FallGuardService.dismissFallAlert(context)
            done(true)
            return
        }
        io.flutter.plugin.common.MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .invokeMethod("nativeCancelFall", null, object : io.flutter.plugin.common.MethodChannel.Result {
                override fun success(result: Any?) = done(result as? Boolean ?: true)
                override fun error(code: String, msg: String?, details: Any?) = done(false)
                override fun notImplemented() = done(false)
            })
    }

    fun sendNow(context: Context) {
        val native = FallGuardService.nativeCountdown
        if (native != null && native.isActive()) {
            native.sendNow()
            return
        }
        val engine = FallGuardService.flutterEngine ?: return
        io.flutter.plugin.common.MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .invokeMethod("nativeSendNow", null)
    }
}
