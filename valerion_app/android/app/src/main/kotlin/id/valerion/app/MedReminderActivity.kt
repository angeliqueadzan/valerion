package id.valerion.app

import android.app.Activity
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import java.lang.ref.WeakReference
import java.time.Instant

/**
 * Full-screen medication reminder for when the app is not in front (problem
 * 2, 2026-11-27). Mirrors MedicationReminderOverlay visually 1:1: tinted bell
 * icon, title, hairline-bordered white card, and two full-width icon+label
 * actions (SUDAH DIMINUM and LEWATI / NANTI).
 *
 * Reminders that fire while one is showing are queued and shown one after
 * the other, each with its own slot, so two medications due close together
 * are both answered. Answering either button marks the slot handled in shared
 * native+Flutter storage so the in-app watcher never shows it a second time.
 */
class MedReminderActivity : Activity() {
    companion object {
        private const val EXTRA_ID = "schedule_id"
        private const val EXTRA_NAME = "name"
        private const val EXTRA_DOSE = "dose"
        private const val EXTRA_MEAL = "meal"
        private const val EXTRA_TIME = "time"
        private const val EXTRA_SLOT = "slot_iso"
        private const val EXTRA_SLOT_EPOCH_SEC = "slot_epoch_sec"
        const val EXTRA_NOTIFICATION_ID = "notification_id"

        private const val COLOR_LEAF_DEEP = 0xFF527E22.toInt() // ValerionTheme.refLeafDeep
        private const val COLOR_LEAF_TINT = 0x1F527E22 // refLeafDeep 12%
        private const val COLOR_TEAL = 0xFF006280.toInt() // refTeal
        private const val COLOR_TEAL_TINT = 0x1A006280 // refTeal 10%
        private const val COLOR_TEXT = 0xFF1F2933.toInt() // darkText
        private const val COLOR_MUTED = 0xFF54606D.toInt() // mutedText
        private const val COLOR_BG = 0xFFF2F2F7.toInt() // softWhite
        private const val COLOR_HAIRLINE = 0x293C3C43 // ValerionTheme.hairline
        private const val COLOR_ERROR = 0xFFC73E3E.toInt()

        private var current: WeakReference<MedReminderActivity>? = null
        private val mainHandler = Handler(Looper.getMainLooper())

        fun intent(
            context: Context,
            r: MedReminder,
            time: String,
            slotIso: String,
            slotEpochSec: Long,
        ): Intent =
            Intent(context, MedReminderActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
                putExtra(EXTRA_ID, r.scheduleId)
                putExtra(EXTRA_NAME, r.name)
                putExtra(EXTRA_DOSE, r.dose)
                putExtra(EXTRA_MEAL, r.mealLabel)
                putExtra(EXTRA_TIME, time)
                putExtra(EXTRA_SLOT, slotIso)
                putExtra(EXTRA_SLOT_EPOCH_SEC, slotEpochSec)
            }

        /** Closes or removes a slot if Flutter already answered it in-app. */
        fun dismissSlotIfShowing(scheduleId: String, slotEpochSec: Long) {
            mainHandler.post {
                val act = current?.get() ?: return@post
                if (act.isFinishing) return@post
                val key = MedReminderScheduler.slotKey(scheduleId, slotEpochSec)
                val removed = act.queue.removeAll { it.slotKey == key }
                if (removed) act.render()
            }
        }
    }

    private data class Due(
        val scheduleId: String,
        val name: String,
        val dose: String,
        val meal: String,
        val slotIso: String,
        val slotEpochSec: Long,
        val notificationId: Int,
    ) {
        val slotKey get() = MedReminderScheduler.slotKey(scheduleId, slotEpochSec)
    }

    private val queue = ArrayDeque<Due>()
    private var inFlight = false

    private lateinit var nameView: TextView
    private lateinit var detailView: TextView
    private lateinit var errorView: TextView
    private lateinit var takenButton: LinearLayout
    private lateinit var takenLabel: TextView
    private lateinit var laterButton: LinearLayout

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
        setContentView(buildLayout())
        applyLightNavBar()
        enqueue(intent)
        render()
    }

    override fun onDestroy() {
        if (current?.get() === this) current = null
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        enqueue(intent)
        render()
    }

    private fun enqueue(intent: Intent?) {
        val id = intent?.getStringExtra(EXTRA_ID) ?: return
        val slot = intent.getStringExtra(EXTRA_SLOT) ?: return
        var epochSec = intent.getLongExtra(EXTRA_SLOT_EPOCH_SEC, -1L)
        if (epochSec < 0L) {
            epochSec = try {
                Instant.parse(slot).epochSecond
            } catch (_: Exception) {
                return
            }
        }
        if (MedReminderScheduler.isHandled(this, id, epochSec)) return
        val due = Due(
            id,
            intent.getStringExtra(EXTRA_NAME).orEmpty(),
            intent.getStringExtra(EXTRA_DOSE).orEmpty(),
            intent.getStringExtra(EXTRA_MEAL).orEmpty(),
            slot,
            epochSec,
            intent.getIntExtra(EXTRA_NOTIFICATION_ID, 0),
        )
        // The notification tap and the direct start can both deliver the
        // same slot: keep it once.
        if (queue.none { it.slotKey == due.slotKey }) queue.addLast(due)
    }

    private fun render() {
        val current = queue.firstOrNull()
        if (current == null) {
            finish()
            return
        }
        nameView.text = current.name
        detailView.text = "${current.dose} • ${current.meal}"
        takenButton.isEnabled = !inFlight
        laterButton.isEnabled = !inFlight
        takenButton.alpha = if (inFlight) 0.7f else 1f
        laterButton.alpha = if (inFlight) 0.7f else 1f
        takenLabel.text = if (inFlight) "MENCATAT..." else "SUDAH DIMINUM"
    }

    private fun onTaken() {
        val current = queue.firstOrNull() ?: return
        if (inFlight) return
        inFlight = true
        errorView.visibility = View.GONE
        render()
        MedReminderClient.runAsync {
            val outcome = MedReminderClient.recordAdherence(this, current.scheduleId, current.slotIso)
            runOnUiThread {
                inFlight = false
                when (outcome) {
                    MedReminderClient.Outcome.OK -> {
                        MedReminderScheduler.markHandled(this, current.scheduleId, current.slotEpochSec)
                        FallGuardService.notifyMedReminderHandled(current.scheduleId, current.slotEpochSec)
                        Toast.makeText(this, "Tercatat: ${current.name}", Toast.LENGTH_SHORT).show()
                        resolve(current)
                    }
                    MedReminderClient.Outcome.AUTH, MedReminderClient.Outcome.NO_CREDENTIALS ->
                        showError("Dosis TIDAK tercatat: sesi habis. Buka aplikasi Valerion, lalu tekan SUDAH DIMINUM di sana.")
                    MedReminderClient.Outcome.FAILED ->
                        showError("Dosis TIDAK tercatat. Periksa koneksi, lalu tekan SUDAH DIMINUM lagi.")
                }
                render()
            }
        }
    }

    /** Same as the in-app LEWATI / NANTI: remind again later, nothing is recorded. */
    private fun onLater() {
        val current = queue.firstOrNull() ?: return
        if (inFlight) return
        val again = MedReminderScheduler.snooze(this, current.scheduleId, current.slotEpochSec)
        if (again) {
            FallGuardService.notifyMedReminderSnoozed(current.scheduleId, current.slotEpochSec)
        } else {
            FallGuardService.notifyMedReminderHandled(current.scheduleId, current.slotEpochSec)
        }
        val message = if (again) {
            "Diingatkan lagi ${MedReminderScheduler.SNOOZE_MINUTES} menit lagi."
        } else {
            "Tidak diingatkan lagi. Kalau sudah diminum, catat di Obat Saya."
        }
        Toast.makeText(this, message, Toast.LENGTH_LONG).show()
        resolve(current)
        render()
    }

    private fun resolve(due: Due) {
        queue.removeFirstOrNull()
        errorView.visibility = View.GONE
        if (due.notificationId != 0) {
            getSystemService(NotificationManager::class.java).cancel(due.notificationId)
        }
    }

    private fun showError(text: String) {
        errorView.text = text
        errorView.visibility = View.VISIBLE
    }

    private fun applyLightNavBar() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.insetsController?.setSystemBarsAppearance(
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                    WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS,
                WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or
                    WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS,
            )
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility =
                View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
        }
    }

    private fun dpF(v: Float): Float =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, resources.displayMetrics)

    private fun dp(v: Int): Int = dpF(v.toFloat()).toInt()

    private fun extraBoldTypeface(): Typeface =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            Typeface.create(Typeface.DEFAULT, 800, false)
        } else {
            Typeface.DEFAULT_BOLD
        }

    private fun buildActionButton(
        iconRes: Int,
        labelText: String,
        bgColor: Int,
        fgColor: Int,
        rippleColor: Int,
        onClick: () -> Unit,
    ): Pair<LinearLayout, TextView> {
        val shape = GradientDrawable().apply {
            cornerRadius = dpF(16f)
            setColor(bgColor)
        }
        val bg = RippleDrawable(ColorStateList.valueOf(rippleColor), shape, null)
        val iconView = ImageView(this).apply {
            setImageResource(iconRes)
            setColorFilter(fgColor)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        val labelView = TextView(this).apply {
            text = labelText
            setTextColor(fgColor)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            typeface = extraBoldTypeface()
        }
        val row = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            background = bg
            isClickable = true
            isFocusable = true
            contentDescription = labelText
            addView(iconView, LinearLayout.LayoutParams(dp(32), dp(32)))
            addView(labelView, LinearLayout.LayoutParams(-2, -2).apply { leftMargin = dp(12) })
            setOnClickListener { onClick() }
        }
        return row to labelView
    }

    // Mirrors medication_reminder_overlay.dart 1:1 (TintedIcon 112dp, title 36sp,
    // hairline-bordered white card radius 28dp, stacked 76dp icon+label buttons).
    private fun buildLayout(): LinearLayout {
        val basePad = dp(24)
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setBackgroundColor(COLOR_BG)
            setPadding(basePad, basePad, basePad, basePad)
            setOnApplyWindowInsetsListener { v, insets ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    val sys = insets.getInsets(WindowInsets.Type.systemBars())
                    v.setPadding(
                        basePad + sys.left,
                        basePad + sys.top,
                        basePad + sys.right,
                        basePad + sys.bottom,
                    )
                } else {
                    @Suppress("DEPRECATION")
                    v.setPadding(
                        basePad + insets.systemWindowInsetLeft,
                        basePad + insets.systemWindowInsetTop,
                        basePad + insets.systemWindowInsetRight,
                        basePad + insets.systemWindowInsetBottom,
                    )
                }
                insets
            }
        }

        // Top Spacer
        root.addView(View(this), LinearLayout.LayoutParams(-1, 0, 1f))

        // TintedIcon(notifications_active_rounded, refLeafDeep, size=112, iconSize=64)
        val bellContainer = FrameLayout(this).apply {
            background = GradientDrawable().apply {
                cornerRadius = dpF(112f * 0.3f)
                setColor(COLOR_LEAF_TINT)
            }
        }
        val bellIcon = ImageView(this).apply {
            setImageResource(R.drawable.ic_med_bell)
            setColorFilter(COLOR_LEAF_DEEP)
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        bellContainer.addView(
            bellIcon,
            FrameLayout.LayoutParams(dp(64), dp(64), Gravity.CENTER),
        )
        root.addView(bellContainer, LinearLayout.LayoutParams(dp(112), dp(112)))

        // Title: 'Waktunya minum obat'
        root.addView(TextView(this).apply {
            text = "Waktunya minum obat"
            setTextColor(COLOR_TEXT)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 36f)
            setLineSpacing(0f, 1.15f)
            typeface = extraBoldTypeface()
            gravity = Gravity.CENTER
        }, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(24) })

        // Medicine Card (white, radius 28dp, 0.5dp hairline outline)
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(24), dp(28), dp(24), dp(28))
            background = GradientDrawable().apply {
                cornerRadius = dpF(28f)
                setColor(Color.WHITE)
                setStroke(maxOf(1, dpF(0.5f).toInt()), COLOR_HAIRLINE)
            }
        }
        nameView = TextView(this).apply {
            setTextColor(COLOR_TEXT)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 32f)
            typeface = extraBoldTypeface()
            gravity = Gravity.CENTER
        }
        detailView = TextView(this).apply {
            setTextColor(COLOR_MUTED)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            gravity = Gravity.CENTER
        }
        card.addView(nameView)
        card.addView(detailView, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
        root.addView(card, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(28) })

        errorView = TextView(this).apply {
            setTextColor(COLOR_ERROR)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f)
            typeface = extraBoldTypeface()
            gravity = Gravity.CENTER
            visibility = View.GONE
        }
        root.addView(errorView, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(16) })

        // Bottom Spacer
        root.addView(View(this), LinearLayout.LayoutParams(-1, 0, 1f))

        val (takenRow, takenLbl) = buildActionButton(
            iconRes = R.drawable.ic_med_check_circle,
            labelText = "SUDAH DIMINUM",
            bgColor = COLOR_LEAF_DEEP,
            fgColor = Color.WHITE,
            rippleColor = 0x33FFFFFF,
            onClick = ::onTaken,
        )
        takenButton = takenRow
        takenLabel = takenLbl
        root.addView(takenButton, LinearLayout.LayoutParams(-1, dp(76)))

        val (laterRow, _) = buildActionButton(
            iconRes = R.drawable.ic_med_schedule,
            labelText = "LEWATI / NANTI",
            bgColor = COLOR_TEAL_TINT,
            fgColor = COLOR_TEAL,
            rippleColor = 0x22006280,
            onClick = ::onLater,
        )
        laterButton = laterRow
        root.addView(laterButton, LinearLayout.LayoutParams(-1, dp(76)).apply { topMargin = dp(12) })

        return root
    }
}
