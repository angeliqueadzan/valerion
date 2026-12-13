package id.valerion.app

import android.app.NotificationManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        /// True between onResume and onPause: the Flutter overlay is visible,
        /// so FallAlertActivity must not be stacked on top of it.
        @Volatile internal var inForeground = false
    }

    private val CHANNEL = "valerion/fall_guard"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        applyFallAlertWindowState(intent)
    }

    override fun onResume() {
        super.onResume()
        inForeground = true
    }

    override fun onPause() {
        inForeground = false
        super.onPause()
    }

    // launchMode="singleTop": a second launch (tapping the fall-alert
    // notification while MainActivity is already on top) arrives here
    // instead of a fresh onCreate.
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // Keep getIntent() in sync: Activity.onNewIntent does not update it,
        // so a later recreation would otherwise replay the original action.
        setIntent(intent)
        applyFallAlertWindowState(intent)
    }

    /// Wakes the screen and shows this Activity over the lock screen when
    /// launched from the fall-alert full-screen intent (FallGuardService.
    /// showFallAlert) — without this, the countdown/cancel overlay is
    /// invisible whenever the screen was off, so it can never actually be
    /// cancelled (reports-history/bugs/kritis/
    /// fallguard-overlay-tidak-muncul-layar-mati.md). Explicitly clears the
    /// flags for any other launch, so the app does not keep bypassing the
    /// lock screen afterward.
    private fun applyFallAlertWindowState(intent: Intent?) {
        val showAlert = intent?.action == FallGuardService.ACTION_SHOW_FALL_ALERT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(showAlert)
            setTurnScreenOn(showAlert)
        } else if (showAlert) {
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
            )
        } else {
            window.clearFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
            )
        }
    }

    /// Clears only the fall-alert action from the retained intent, keeping any
    /// extras a different flow (push deep link) may have attached. Replacing
    /// the whole intent with a blank one would drop those extras.
    private fun clearFallAlertAction(intent: Intent?) {
        if (intent?.action == FallGuardService.ACTION_SHOW_FALL_ALERT) {
            intent.setAction(null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Binds the sensor EventChannel to this engine as well as storing it.
        FallGuardService.attachEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "persistCredentials" -> {
                    // Called on every login/token refresh (auth_provider.dart),
                    // independent of FallGuard's own start/stop lifecycle — the
                    // SOS Widget/lock-screen action (FR-06, SosBroadcastReceiver)
                    // must be able to authenticate even if startService below
                    // never ran or failed (missing permission, plugin
                    // exception). "startService" below still persists too;
                    // this is the more direct, FallGuard-independent path.
                    persistCredentials(
                        call.argument<String>("authToken"),
                        call.argument<String>("baseUrl")
                    )
                    result.success(true)
                }
                "startService" -> {
                    // Dart hands down the JWT + API base URL so the service can
                    // post location updates while the app is backgrounded.
                    val token = call.argument<String>("authToken")
                    val baseUrl = call.argument<String>("baseUrl")
                    FallGuardService.authToken = token
                    FallGuardService.apiBaseUrl = baseUrl
                    persistCredentials(token, baseUrl)

                    // No valid foreground type without location permission:
                    // report false so Dart falls back to sensors_plus instead
                    // of starting a service that would crash in startForeground.
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                        FallGuardService.foregroundTypeMask(this) == null
                    ) {
                        result.success(false)
                        return@setMethodCallHandler
                    }

                    // FR-26: from here on monitoring is EXPECTED. If the
                    // service is later found dead without a logout, the
                    // watchdog reports it.
                    MonitoringWatchdog.onMonitoringRequested(applicationContext)

                    val intent = Intent(this, FallGuardService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                }
                "stopService" -> {
                    FallGuardService.markStopping()
                    // Deliberate stop (logout): monitoring is no longer
                    // expected, so the watchdog must not report it (FR-26).
                    MonitoringWatchdog.onMonitoringStoppedIntentionally(applicationContext)
                    // Drop the persisted credentials so a later restart can
                    // never post with a logged-out token.
                    try {
                        FallGuardService.credentialPrefs(this).edit().clear().apply()
                    } catch (e: Exception) {
                        // Best-effort: in-memory vars are still cleared below
                        // via the service's own onDestroy path.
                    }
                    val intent = Intent(this, FallGuardService::class.java)
                    stopService(intent)
                    result.success(true)
                }
                "isServiceRunning" -> {
                    result.success(FallGuardService.serviceRunning)
                }
                "canUseFullScreenIntent" -> {
                    // Android 14+ denies USE_FULL_SCREEN_INTENT by default for
                    // apps that are not calling/alarm apps, which silently
                    // demotes the fall alert to a heads-up notification and
                    // leaves the screen off.
                    val ok = Build.VERSION.SDK_INT < 34 ||
                        getSystemService(NotificationManager::class.java)
                            .canUseFullScreenIntent()
                    result.success(ok)
                }
                "openFullScreenIntentSettings" -> {
                    if (Build.VERSION.SDK_INT >= 34) {
                        startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                                Uri.parse("package:$packageName")
                            )
                        )
                    }
                    result.success(true)
                }
                "syncMedReminders" -> {
                    // Dart hands down the schedule list after every successful
                    // GET /medications; native owns the alarms (MedReminder.kt).
                    val raw = call.argument<List<Map<String, Any?>>>("schedules") ?: emptyList()
                    val list = raw.mapNotNull { m ->
                        val id = m["id"] as? String ?: return@mapNotNull null
                        MedReminder(
                            scheduleId = id,
                            name = m["name"] as? String ?: "",
                            dose = m["dose"] as? String ?: "",
                            mealLabel = m["meal_label"] as? String ?: "",
                            times = (m["times"] as? List<*>)?.mapNotNull { it as? String } ?: emptyList(),
                        )
                    }
                    MedReminderClient.runAsync { MedReminderScheduler.sync(applicationContext, list) }
                    result.success(true)
                }
                "clearMedReminders" -> {
                    MedReminderClient.runAsync { MedReminderScheduler.clear(applicationContext) }
                    result.success(true)
                }
                "markMedReminderHandled" -> {
                    val scheduleId = call.argument<String>("scheduleId")
                    val slotEpochSec = (call.argument<Number>("slotEpochSec"))?.toLong()
                    if (!scheduleId.isNullOrEmpty() && slotEpochSec != null) {
                        MedReminderClient.runAsync {
                            MedReminderScheduler.markHandled(applicationContext, scheduleId, slotEpochSec)
                        }
                        MedReminderActivity.dismissSlotIfShowing(scheduleId, slotEpochSec)
                    }
                    result.success(true)
                }
                "snoozeMedReminder" -> {
                    val scheduleId = call.argument<String>("scheduleId")
                    val slotEpochSec = (call.argument<Number>("slotEpochSec"))?.toLong()
                    if (scheduleId.isNullOrEmpty() || slotEpochSec == null) {
                        result.error("bad_args", "scheduleId and slotEpochSec are required", null)
                    } else {
                        MedReminderClient.runAsync {
                            val again = MedReminderScheduler.snooze(applicationContext, scheduleId, slotEpochSec)
                            runOnUiThread { result.success(again) }
                        }
                        MedReminderActivity.dismissSlotIfShowing(scheduleId, slotEpochSec)
                    }
                }
                "getSnoozedMedReminders" -> {
                    MedReminderClient.runAsync {
                        val keys = MedReminderScheduler.snoozedKeys(applicationContext)
                        runOnUiThread { result.success(keys) }
                    }
                }
                "getHandledMedReminders" -> {
                    MedReminderClient.runAsync {
                        val keys = MedReminderScheduler.handledKeys(applicationContext)
                        runOnUiThread { result.success(keys) }
                    }
                }
                "canDrawOverlays" -> {
                    // "Display over other apps": the only way Android lets the
                    // fall alert screen appear while the phone is unlocked and
                    // in use (home screen / another app).
                    result.success(FallGuardService.canDrawOverlays(this))
                }
                "openOverlaySettings" -> {
                    startActivity(
                        Intent(
                            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:$packageName")
                        )
                    )
                    result.success(true)
                }
                "showFallAlert" -> {
                    val remaining = call.argument<Int>("remainingSeconds")
                        ?: NativeFallCountdown.COUNTDOWN_SECONDS
                    FallGuardService.showFallAlert(this, remainingSeconds = remaining)
                    result.success(true)
                }
                "adoptNativeFall" -> {
                    // D9: Dart came up while the native fallback owns a live
                    // countdown. Returns {remainingSeconds, detectedAtMs} and
                    // stops the native side without sending, or null.
                    result.success(FallGuardService.adoptNativeFall())
                }
                "dismissFallAlert" -> {
                    FallGuardService.dismissFallAlert(this)
                    // In case the HW cancels from the in-app overlay while
                    // this Activity is already the one on top (flags were
                    // never reset by a fresh onCreate/onNewIntent).
                    applyFallAlertWindowState(null)
                    clearFallAlertAction(getIntent())
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        FallGuardService.detachEngine()
        super.onDestroy()
    }

    /// Persist for START_STICKY restarts and for the SOS Widget/lock-screen
    /// action: after process death the FallGuard service restarts without a
    /// fresh startService() call, and the widget's BroadcastReceiver never
    /// goes through Dart at all — both read these credentials back from the
    /// encrypted store instead.
    private fun persistCredentials(token: String?, baseUrl: String?) {
        // K-07: Dart also calls this after a silent session refresh. A
        // running service must switch to the new JWT immediately — it reads
        // the in-memory copy first — and drop the 1 h "token was rejected"
        // backoff, which belonged to the old token.
        FallGuardService.onFreshCredentials(token, baseUrl)
        try {
            FallGuardService.credentialPrefs(this).edit()
                .putString("auth_token", token)
                .putString("api_base_url", baseUrl)
                .putLong("last_auth_failure_at", 0L)
                .apply()
        } catch (e: Exception) {
            // Best-effort: in-memory vars (set separately by callers that
            // have them, e.g. FallGuardService.authToken) still work until
            // the next process death.
        }
    }
}
