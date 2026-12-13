package id.valerion.app

import android.Manifest
import android.app.Notification
import android.app.PendingIntent
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.BatteryManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

class FallGuardService : Service(), SensorEventListener {

    companion object {
        const val CHANNEL_ID = "valerion_fall_guard_channel"
        const val NOTIFICATION_ID = 1001
        const val SENSOR_EVENT_CHANNEL = "valerion/sensor_events"

        // Alarm-style channel/notification for the fall-suspected countdown,
        // separate from the silent CHANNEL_ID monitoring notification above —
        // this one must actually wake the screen from locked/off (see
        // reports-history/bugs/kritis/fallguard-overlay-tidak-muncul-layar-mati.md).
        const val FALL_ALERT_CHANNEL_ID = "valerion_fall_alert_channel"
        const val FALL_ALERT_NOTIFICATION_ID = 1002
        const val ACTION_SHOW_FALL_ALERT = "id.valerion.app.ACTION_SHOW_FALL_ALERT"

        /// Posts the full-screen-intent notification that wakes the screen
        /// and brings MainActivity to front over the lock screen (its
        /// onCreate/onNewIntent reads ACTION_SHOW_FALL_ALERT and sets
        /// showWhenLocked/turnScreenOn — Dart's _beginCountdown() calls this
        /// via the "showFallAlert" MethodChannel case in MainActivity).
        /// Called from a Context that may or may not be this service's own.
        fun showFallAlert(
            context: Context,
            withCancelAction: Boolean = false,
            remainingSeconds: Int = NativeFallCountdown.COUNTDOWN_SECONDS,
        ) {
            ensureFallAlertChannel(context)
            fallAlertActive = true
            // Full-screen + tap target is the native alert screen, not
            // MainActivity: its first frame is the countdown, never the
            // beranda (see FallAlertActivity KDoc).
            val intent = FallAlertActivity.intent(context, remainingSeconds)
            val pendingIntent = PendingIntent.getActivity(
                context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val builder = NotificationCompat.Builder(context, FALL_ALERT_CHANNEL_ID)
                .setContentTitle("Kemungkinan jatuh terdeteksi")
                .setContentText("Ketuk untuk membuka dan batalkan jika Anda baik-baik saja")
                .setSmallIcon(android.R.drawable.ic_menu_call)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_ALARM)
                .setFullScreenIntent(pendingIntent, true)
                .setContentIntent(pendingIntent)
                .setOngoing(true)
            if (withCancelAction) {
                // D9: Flutter engine is gone, so the in-app CANCEL button does
                // not exist yet — this action is the only way to abort the
                // native countdown without opening the app.
                val cancelIntent = Intent(context, FallCancelReceiver::class.java).apply {
                    action = FallCancelReceiver.ACTION_CANCEL_FALL
                }
                val cancelPending = PendingIntent.getBroadcast(
                    context, 1, cancelIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                builder.addAction(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    "SAYA BAIK-BAIK SAJA",
                    cancelPending
                )
            }
            val notification = builder.build()
            ContextCompat.getSystemService(context, NotificationManager::class.java)
                ?.notify(FALL_ALERT_NOTIFICATION_ID, notification)
            // The full-screen intent only fires with the screen off or the
            // keyguard up; on the home screen / another app Android demotes
            // it to a heads-up. Start the screen directly in that case.
            val launched = FallAlertActivity.launchIfBackground(context, remainingSeconds)
            android.util.Log.i(
                LOG_TAG,
                "fall alert shown fsiAllowed=${canUseFullScreenIntent(context)} " +
                    "overlayAllowed=${canDrawOverlays(context)} directLaunch=$launched " +
                    "appInForeground=${MainActivity.inForeground}"
            )
        }

        /// The app's Silent Mode (SilentModeProvider), read from the
        /// shared_preferences plugin store so it also works with the Flutter
        /// engine gone. Unreadable -> false: the alarm sounds.
        internal fun isAppSilentMode(context: Context): Boolean = try {
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getBoolean("flutter.valerion.silentMode", false)
        } catch (e: Exception) {
            false
        }

        /// FallGuardProvider.freeFallGatePrefKey from the plugin store; same
        /// default (OFF = Bab 3 baseline) when unreadable.
        internal fun isFreeFallGateOn(context: Context): Boolean = try {
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getBoolean("flutter.valerion.fallGuard.freeFallGate", false)
        } catch (e: Exception) {
            false
        }

        internal fun canUseFullScreenIntent(context: Context): Boolean =
            Build.VERSION.SDK_INT < 34 ||
                context.getSystemService(NotificationManager::class.java).canUseFullScreenIntent()

        internal fun canDrawOverlays(context: Context): Boolean =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
                android.provider.Settings.canDrawOverlays(context)

        /// Cancels the fall-alert notification. Called on cancel/acknowledge
        /// from Dart ("dismissFallAlert") — does NOT touch MainActivity's
        /// showWhenLocked/turnScreenOn flags, that reset happens in
        /// MainActivity itself (it has no Activity reference here).
        fun dismissFallAlert(context: Context) {
            ContextCompat.getSystemService(context, NotificationManager::class.java)
                ?.cancel(FALL_ALERT_NOTIFICATION_ID)
            fallAlertActive = false
            FallAlertActivity.finishIfShowing()
        }

        /// True from showFallAlert() until dismissFallAlert(), whichever side
        /// (Dart or native) owns the countdown, including while its SOS is
        /// being sent. A medication reminder never covers it (problem 2).
        @Volatile internal var fallAlertActive = false

        private fun ensureFallAlertChannel(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    FALL_ALERT_CHANNEL_ID,
                    "FallGuard Alert",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Peringatan kemungkinan jatuh terdeteksi"
                    // Deliberately left at system defaults (sound+vibration
                    // ON) — unlike CHANNEL_ID's monitoring notification,
                    // this one must grab attention through a pocket/lock
                    // screen, same reasoning as FallAlarmService.
                }
                context.getSystemService(NotificationManager::class.java)
                    .createNotificationChannel(channel)
            }
        }

        internal var flutterEngine: FlutterEngine? = null
        private var sensorEventSink: EventChannel.EventSink? = null

        // D9 native fallback, live only between onCreate() and onDestroy().
        // Fed samples only while sensorEventSink == null (Dart not listening);
        // Dart stays the single detector whenever it is alive.
        @Volatile internal var nativeCountdown: NativeFallCountdown? = null
        private var nativeDetector: NativeFallDetector? = null

        /// Called by MainActivity when Dart starts monitoring after the
        /// process was dead. See [NativeFallCountdown.adopt].
        internal fun adoptNativeFall(): Map<String, Any>? = nativeCountdown?.adopt()

        // Credentials handed down from Dart when the service is started, so the
        // service can PATCH location updates on its own while the app is in the
        // background (the JWT lives in Flutter secure storage, not in native).
        internal var authToken: String? = null
        internal var apiBaseUrl: String? = null

        // Set when stopService() is called explicitly, so onDestroy() knows not
        // to restart itself. Without this the service resurrects on every stop.
        private var stoppingIntentionally = false

        // Live lifecycle flag, set in onCreate()/onDestroy(). Backs the
        // `isServiceRunning` MethodChannel call in MainActivity.
        internal var serviceRunning = false

        // Last time a location post was rejected as unauthorized (401/403).
        // Posts back off for 1 h afterwards instead of spamming a dead token;
        // the next app-open startService() hands down a fresh JWT.
        @Volatile private var lastAuthFailureAt = 0L

        /// Called by MainActivity whenever Dart hands down credentials
        /// (login, cold start, silent session refresh - K-07). Null values
        /// are ignored so a partial call can never blank a working token.
        /// Clears the auth-failure backoff: it described the previous token.
        internal fun onFreshCredentials(token: String?, baseUrl: String?) {
            if (token != null) authToken = token
            if (baseUrl != null) apiBaseUrl = baseUrl
            if (token != null) lastAuthFailureAt = 0L
        }

        // Laju sampling tetap 50 Hz (D2, 2026-11-15).
        //
        // Sebelumnya adaptif: 10 Hz saat diam, 5 Hz pukul 22:00-06:00. Dihapus karena
        // puncak impak jatuh berlangsung puluhan milidetik - pada 5 Hz (200 ms/sampel)
        // impak bisa terlewat, sehingga sensitivitas deteksi menjadi fungsi jam. Itu
        // confound untuk Bab 4 dan risiko nyata pada jatuh malam hari.
        //
        // 50 Hz = 20_000 mikrodetik (SensorManager memakai mikrodetik, bukan Hz).
        // The OS treats this as a hint: delivery may be faster, and on some
        // devices slower under load - the real rate must be measured on device.
        private const val RATE_US = 20_000
        private const val RATE_HZ = 1_000_000 / RATE_US

        private const val LOG_TAG = "FallGuard"

        /// Called by MainActivity once the FlutterEngine exists. The EventChannel
        /// is bound to the engine (not to a service instance), so it must be set
        /// up here rather than in onCreate() — the service may start before or
        /// after the engine is ready.
        internal fun attachEngine(engine: FlutterEngine) {
            flutterEngine = engine
            val channel = EventChannel(engine.dartExecutor.binaryMessenger, SENSOR_EVENT_CHANNEL)
            channel.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    sensorEventSink = events
                    // Dart takes over detection: drop any half-observed native
                    // window so the two detectors never share a state. An
                    // active native countdown is left alone for adoptNativeFall().
                    if (nativeCountdown?.isActive() != true) nativeDetector?.reset()
                }

                override fun onCancel(arguments: Any?) {
                    sensorEventSink = null
                }
            })
        }

        internal fun markStopping() {
            stoppingIntentionally = true
        }

        /// Symmetric counterpart to [attachEngine], called from
        /// MainActivity.onDestroy(). sensorEventSink is private to this
        /// class, so MainActivity could not null it directly — it was only
        /// nulling flutterEngine, leaving a stale EventSink reference to a
        /// destroyed engine (A4,
        /// reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md).
        internal fun detachEngine() {
            flutterEngine = null
            sensorEventSink = null
        }

        private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

        /** Immediately notifies Flutter in foreground that a medication alarm fired. */
        internal fun notifyMedReminderFired(scheduleId: String, slotEpochSec: Long, time: String) {
            mainHandler.post {
                val engine = flutterEngine ?: return@post
                io.flutter.plugin.common.MethodChannel(
                    engine.dartExecutor.binaryMessenger,
                    "valerion/fall_guard"
                ).invokeMethod(
                    "medReminderFired",
                    mapOf(
                        "scheduleId" to scheduleId,
                        "slotEpochSec" to slotEpochSec,
                        "time" to time,
                    )
                )
            }
        }

        /** Tells Flutter the native screen postponed a slot: close the in-app pop-up. */
        internal fun notifyMedReminderSnoozed(scheduleId: String, slotEpochSec: Long) {
            mainHandler.post {
                val engine = flutterEngine ?: return@post
                io.flutter.plugin.common.MethodChannel(
                    engine.dartExecutor.binaryMessenger,
                    "valerion/fall_guard"
                ).invokeMethod(
                    "medReminderSnoozed",
                    mapOf("scheduleId" to scheduleId, "slotEpochSec" to slotEpochSec)
                )
            }
        }

        /** Tells Flutter when native MedReminderActivity handled a slot. */
        internal fun notifyMedReminderHandled(scheduleId: String, slotEpochSec: Long) {
            mainHandler.post {
                val engine = flutterEngine ?: return@post
                io.flutter.plugin.common.MethodChannel(
                    engine.dartExecutor.binaryMessenger,
                    "valerion/fall_guard"
                ).invokeMethod(
                    "medReminderHandled",
                    mapOf(
                        "scheduleId" to scheduleId,
                        "slotEpochSec" to slotEpochSec,
                    )
                )
            }
        }

        /**
         * Encrypted store for the JWT + API base URL handed down by Dart.
         * The in-memory companion vars die with the process, but a
         * START_STICKY restart recreates the service WITHOUT a fresh
         * startService() call — [sendLocationToBackend] falls back to these
         * persisted values so background GPS posts survive process death.
         * Cleared on explicit stop (logout).
         */
        /**
         * Foreground-service type bits the current runtime permissions allow,
         * or null when the service must not start at all. On Android 14+
         * startForeground() throws SecurityException if a declared type's
         * runtime prerequisite is missing, so the type is derived from what
         * is actually granted: location needs ACCESS_*_LOCATION, health needs
         * ACTIVITY_RECOGNITION. Without location there is no valid type.
         */
        internal fun foregroundTypeMask(context: Context): Int? {
            fun granted(p: String) =
                ContextCompat.checkSelfPermission(context, p) == PackageManager.PERMISSION_GRANTED
            val hasLocation = granted(Manifest.permission.ACCESS_FINE_LOCATION) ||
                granted(Manifest.permission.ACCESS_COARSE_LOCATION)
            if (!hasLocation) return null
            var mask = ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            if (granted(Manifest.permission.ACTIVITY_RECOGNITION)) {
                mask = mask or ServiceInfo.FOREGROUND_SERVICE_TYPE_HEALTH
            }
            return mask
        }

        internal fun credentialPrefs(context: Context): SharedPreferences {
            val masterKey = MasterKey.Builder(context)
                .setKeyScheme(MasterKey.KeyScheme.AES256_GCM)
                .build()
            return EncryptedSharedPreferences.create(
                context,
                "valerion_fallguard",
                masterKey,
                EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM
            )
        }
    }

    private lateinit var sensorManager: SensorManager
    private var accelerometer: Sensor? = null
    private var gyroscope: Sensor? = null
    private lateinit var powerManager: PowerManager
    private var wakeLock: PowerManager.WakeLock? = null

    private val httpExecutor = Executors.newSingleThreadExecutor()

    private val locationClient: FusedLocationProviderClient by lazy {
        LocationServices.getFusedLocationProviderClient(this)
    }

    private val MAX_ACCURACY_M = 50f
    private val COARSE_AFTER_MS = 15 * 60 * 1000L

    // Poll GPS every 3 minutes (spec allows 1-5 minutes), with 1 minute as the
    // fastest the system may deliver an update.
    private val locationRequest: LocationRequest = LocationRequest.Builder(
        // High accuracy (GPS): balanced mode is only block-level (~100 m).
        Priority.PRIORITY_HIGH_ACCURACY,
        3 * 60 * 1000L
    ).setMinUpdateIntervalMillis(60 * 1000L)
        .setWaitForAccurateLocation(true)
        .build()

    // Elapsed-realtime of the last fix accurate enough to send.
    private var lastAccurateFixAt = 0L

    private val locationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            result.lastLocation?.let { location ->
                // A coarse fix (indoors, Wi-Fi/cell only) must not move the
                // Guardian's pin off a good one. After a long gap any fix is
                // better than a stale position.
                val now = android.os.SystemClock.elapsedRealtime()
                val accurate = location.hasAccuracy() &&
                    location.accuracy <= MAX_ACCURACY_M
                android.util.Log.d("FallGuard",
                    "location accuracy=${location.accuracy}m accepted=$accurate")
                if (accurate) {
                    lastAccurateFixAt = now
                } else if (lastAccurateFixAt != 0L &&
                    now - lastAccurateFixAt < COARSE_AFTER_MS) {
                    // Keep the pin, but the battery reading must not freeze
                    // for up to 15 min indoors (observed on the A26).
                    sendBatteryToBackend()
                    return@let
                }
                sendLocationToBackend(location.latitude, location.longitude)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        serviceRunning = true

        // Restore the auth-failure backoff across a START_STICKY restart,
        // same reasoning as authToken/apiBaseUrl above: without this, a
        // process restart silently re-enables spamming a token the backend
        // already rejected with 401/403 (A2,
        // reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md).
        if (lastAuthFailureAt == 0L) {
            try {
                lastAuthFailureAt = credentialPrefs(applicationContext)
                    .getLong("last_auth_failure_at", 0L)
            } catch (e: Exception) {
                // Encrypted store unreadable — fall through with backoff off.
            }
        }

        createNotificationChannel()

        sensorManager = getSystemService(SENSOR_SERVICE) as SensorManager
        accelerometer = sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        gyroscope = sensorManager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
        powerManager = getSystemService(POWER_SERVICE) as PowerManager

        // NOT given a timeout (A3 in the audit report proposed
        // acquire(10*60*1000L) as a "safety net" — on review that is wrong:
        // a timed acquire() self-releases after that duration even while
        // the service is still legitimately running for hours, which would
        // let the CPU sleep and degrade sensor delivery during normal long
        // monitoring sessions. That regression is worse than the crash-leak
        // scenario it was meant to guard against. Every known exit path
        // already releases this explicitly (abortStart(), onDestroy()) —
        // no timeout needed on top of that.
        wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "Valerion:FallGuardWakeLock"
        ).also { it.acquire() }

        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val mask = foregroundTypeMask(this)
            if (mask == null) {
                // Callers gate on foregroundTypeMask, so this is a permission
                // revoked between the gate and onCreate. Fail closed.
                abortStart()
                return
            }
            try {
                startForeground(NOTIFICATION_ID, notification, mask)
            } catch (e: Exception) {
                // Catches SecurityException, and on API 31+/34+ also
                // ForegroundServiceStartNotAllowedException (IllegalStateException)
                // and InvalidForegroundServiceTypeException (IllegalArgumentException)
                // — both thrown when the OS restarts this service from a
                // background context (onDestroy's START_STICKY restart) without
                // the usual foreground-start exemption. Narrowly catching only
                // SecurityException let those two escape uncaught, crashing the
                // process — which onDestroy's restart logic would then relaunch
                // into the exact same crash, an unbounded crash-restart loop
                // that abortStart() exists specifically to prevent (A1,
                // reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md).
                abortStart()
                return
            }
        } else {
            try {
                startForeground(NOTIFICATION_ID, notification)
            } catch (e: Exception) {
                // No declared type on this pre-Q overload, so none of the
                // Q+/34+ exceptions above apply here — but leaving this path
                // fully unguarded was itself the gap: any other OEM/ROM
                // RuntimeException here would crash uncaught instead of
                // failing closed the same way as the branch above.
                abortStart()
                return
            }
        }

        val countdown = NativeFallCountdown(applicationContext) { nativeDetector?.reset() }
        nativeCountdown = countdown
        nativeDetector = NativeFallDetector(
            clockMs = { android.os.SystemClock.elapsedRealtime() },
            scheduler = MainLooperScheduler,
            onFallSuspected = { impactElapsedMs ->
                // Convert the monotonic impact time to wall-clock for the API.
                val ageMs = android.os.SystemClock.elapsedRealtime() - impactElapsedMs
                countdown.start(System.currentTimeMillis() - ageMs)
            },
            // Read on every impact candidate: the HW can toggle it in the app
            // while this detector is running.
            freeFallGateEnabled = { isFreeFallGateOn(applicationContext) },
        )

        registerSensors()
        startLocationUpdates()

        // Reached only after startForeground() succeeded: monitoring is
        // really on. Clears any "monitoring stopped" state and re-arms the
        // watchdog (FR-26).
        MonitoringWatchdog.onServiceRunning(applicationContext)
    }

    private object MainLooperScheduler : NativeFallDetector.Scheduler {
        private val handler = android.os.Handler(android.os.Looper.getMainLooper())
        override fun schedule(delayMs: Long, task: () -> Unit): Any {
            val r = Runnable(task)
            handler.postDelayed(r, delayMs)
            return r
        }
        override fun cancel(handle: Any) = handler.removeCallbacks(handle as Runnable)
    }

    /**
     * startForeground() was not possible. Release what onCreate() acquired and
     * stop without the restart in onDestroy(), which would loop on the same
     * missing permission.
     */
    private fun abortStart() {
        stoppingIntentionally = true
        serviceRunning = false
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        stopSelf()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "FallGuard Monitoring",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Memantau deteksi jatuh di latar belakang"
                setSound(null, null)
                enableVibration(false)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        // FR-06 lock-screen quick action: one tap, no confirmation, same
        // native path the home-screen widget uses (SosBroadcastReceiver) —
        // deliberately available without unlocking (notification actions
        // are tappable from the lock screen by default). This action only
        // exists while FallGuard's own notification exists, i.e. while
        // monitoring is active; accepted limitation, see
        // reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md.
        val sosIntent = Intent(this, SosBroadcastReceiver::class.java).apply {
            action = SosBroadcastReceiver.ACTION_WIDGET_SOS
        }
        val sosPendingIntent = PendingIntent.getBroadcast(
            this, 0, sosIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Valerion FallGuard Aktif")
            .setContentText("Memantau pergerakan Anda")
            .setSmallIcon(android.R.drawable.ic_menu_compass)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setOngoing(true)
            .setSilent(true)
            .addAction(android.R.drawable.ic_menu_call, "SOS", sosPendingIntent)
            .build()
    }

    private fun registerSensors() {
        accelerometer?.let { sensorManager.registerListener(this, it, RATE_US) }
        gyroscope?.let { sensorManager.registerListener(this, it, RATE_US) }
        logSessionParameters()
    }

    /**
     * One line per monitoring session with every parameter that affects
     * detection, so a Bab 4 trial can be tied to the exact configuration it
     * ran under (AGENTS.md 3.4: parameters are experimental variables and must
     * be logged). Values are read from the constants the native detector
     * actually uses, never retyped here. Info level on purpose: it must
     * survive in a release build's logcat. No patient data in this line.
     */
    private fun logSessionParameters() {
        android.util.Log.i(
            LOG_TAG,
            "[FallGuard] detector=native" +
                " sampling=${RATE_HZ}Hz" +
                " impact=${NativeFallDetector.IMPACT_THRESHOLD_G}G" +
                " stillness=${NativeFallDetector.STILLNESS_THRESHOLD_G}G/" +
                "${NativeFallDetector.STILLNESS_DURATION_MS / 1000}s" +
                " gyro=${NativeFallDetector.GYRO_CONFIRM_THRESHOLD_RAD_PER_SEC}rad/s" +
                " settle=${NativeFallDetector.POST_IMPACT_SETTLE_GRACE_MS}ms" +
                " countdown=${NativeFallCountdown.COUNTDOWN_SECONDS}s" +
                " accel=${accelerometer != null} gyroSensor=${gyroscope != null}"
        )
    }

    private fun hasLocationPermission(): Boolean {
        return ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun startLocationUpdates() {
        if (!hasLocationPermission()) return
        try {
            locationClient.requestLocationUpdates(locationRequest, locationCallback, mainLooper)
        } catch (e: SecurityException) {
            // Permission revoked between the check and the call — nothing to do
            // but skip location; fall detection continues regardless.
        }
    }

    /** Battery 0..100, or null if the system reports no valid capacity. */
    private fun batteryPercent(): Int? {
        val bm = getSystemService(BATTERY_SERVICE) as? BatteryManager ?: return null
        val pct = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
        return if (pct in 0..100) pct else null
    }

    private fun sendLocationToBackend(latitude: Double, longitude: Double) {
        // Battery rides along with the position; omitted (not 0) when
        // unreadable so the backend keeps the last known value.
        val battery = batteryPercent()
        val body = if (battery != null) {
            "{\"latitude\":$latitude,\"longitude\":$longitude,\"battery_level\":$battery}"
        } else {
            "{\"latitude\":$latitude,\"longitude\":$longitude}"
        }
        patchToBackend("/heart-warrior/location", body)
    }

    /// Battery-only update (PATCH /heart-warrior/battery) for a fix that was
    /// too coarse to move the pin. The backend leaves the position's
    /// updated_at alone, so the map never shows an old position as fresh.
    private fun sendBatteryToBackend() {
        val battery = batteryPercent() ?: return
        patchToBackend("/heart-warrior/battery", "{\"battery_level\":$battery}")
    }

    private fun patchToBackend(path: String, body: String) {
        var token = authToken
        var baseUrl = apiBaseUrl
        if (token == null || baseUrl == null) {
            // Process was restarted (START_STICKY) without a fresh
            // startService() call — recover the persisted credentials.
            try {
                val prefs = credentialPrefs(applicationContext)
                if (token == null) token = prefs.getString("auth_token", null)
                if (baseUrl == null) baseUrl = prefs.getString("api_base_url", null)
            } catch (e: Exception) {
                // Encrypted store unreadable — skip this post, keep detecting.
            }
        }
        val t = token ?: return
        val b = baseUrl ?: return
        // Back off after an auth rejection instead of spamming a dead token;
        // the next app-open startService() hands down a fresh JWT.
        if (System.currentTimeMillis() - lastAuthFailureAt < 3_600_000L) return

        httpExecutor.execute {
            var connection: HttpURLConnection? = null
            try {
                connection = (URL("$b$path").openConnection() as HttpURLConnection).apply {
                    requestMethod = "PATCH"
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Authorization", "Bearer $t")
                    connectTimeout = 15_000
                    readTimeout = 15_000
                    doOutput = true
                }
                OutputStreamWriter(connection.outputStream).use { writer ->
                    writer.write(body)
                    writer.flush()
                }
                val code = connection.responseCode
                if (code == 401 || code == 403) {
                    lastAuthFailureAt = System.currentTimeMillis()
                    try {
                        credentialPrefs(applicationContext).edit()
                            .putLong("last_auth_failure_at", lastAuthFailureAt)
                            .apply()
                    } catch (e: Exception) {
                        // Best-effort — in-memory backoff still works until
                        // the next process restart, same as before this fix.
                    }
                }
            } catch (e: Exception) {
                // Location updates are best-effort: a failed post must never
                // crash or stop the fall-detection service.
            } finally {
                connection?.disconnect()
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        stoppingIntentionally = false
        startLocationUpdates()
        return START_STICKY
    }

    override fun onSensorChanged(event: SensorEvent?) {
        if (event == null) return

        val data = HashMap<String, Any>()
        data["timestamp"] = System.currentTimeMillis()

        when (event.sensor.type) {
            Sensor.TYPE_ACCELEROMETER -> {
                data["type"] = "accelerometer"
                data["x"] = event.values[0]
                data["y"] = event.values[1]
                data["z"] = event.values[2]
                // Resultant in G — same formula as the Dart side
                // (fall_detection/fall_detector.dart :: accelMagnitudeG):
                // M = sqrt(ax^2+ay^2+az^2) / 9.80665. Consumers may use
                // this key directly; Dart also recomputes from x/y/z.
                val magnitudeG = kotlin.math.sqrt(
                    (event.values[0] * event.values[0] +
                            event.values[1] * event.values[1] +
                            event.values[2] * event.values[2]).toDouble()
                ) / 9.80665
                data["magnitude"] = magnitudeG
            }
            Sensor.TYPE_GYROSCOPE -> {
                data["type"] = "gyroscope"
                data["x"] = event.values[0]
                data["y"] = event.values[1]
                data["z"] = event.values[2]
            }
        }

        // K-06: debug-only trace recording, fed from exactly the stream the
        // app consumes (including while no Dart engine is listening), so a
        // recording captures the deployed pipeline rather than a
        // reconstruction. No-op until a trace is started.
        when (event.sensor.type) {
            Sensor.TYPE_ACCELEROMETER -> FallTraceRecorder.onAccel(
                event.timestamp / 1_000_000L,
                event.values[0],
                event.values[1],
                event.values[2]
            )
            Sensor.TYPE_GYROSCOPE -> FallTraceRecorder.onGyro(
                event.values[0],
                event.values[1],
                event.values[2]
            )
        }

        val sink = sensorEventSink
        if (sink != null) {
            sink.success(data)
        } else {
            // D9: Flutter engine/stream is gone (process killed, activity
            // destroyed) — previously these samples were silently dropped.
            when (event.sensor.type) {
                Sensor.TYPE_ACCELEROMETER ->
                    nativeDetector?.onAccel(event.values[0], event.values[1], event.values[2])
                Sensor.TYPE_GYROSCOPE ->
                    nativeDetector?.onGyro(event.values[0], event.values[1], event.values[2])
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    override fun onDestroy() {
        super.onDestroy()
        serviceRunning = false
        sensorManager.unregisterListener(this)
        locationClient.removeLocationUpdates(locationCallback)
        httpExecutor.shutdown()

        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        sensorEventSink = null
        nativeDetector?.reset()
        nativeDetector = null
        nativeCountdown?.shutdown()
        nativeCountdown = null

        // Monitor service (FR-26, K-01): the service is going away and nobody
        // logged out. Tell the Heart Warrior and report to the backend BEFORE
        // the restart attempt below — if that restart succeeds, onCreate
        // clears the notification again; if it does not, the alert stands.
        if (!stoppingIntentionally) {
            MonitoringWatchdog.onServiceDestroyedUnexpectedly(applicationContext)
        }

        // Restart the service if the system killed it (FR-26), but not when the
        // user stopped it deliberately — otherwise stopService() can never win.
        val canRestart = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q ||
            foregroundTypeMask(this) != null
        if (!stoppingIntentionally && canRestart) {
            val restartIntent = Intent(this, FallGuardService::class.java)
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    startForegroundService(restartIntent)
                } else {
                    startService(restartIntent)
                }
            } catch (e: Exception) {
                // Android 12+ may refuse a foreground-service start from the
                // background (ForegroundServiceStartNotAllowedException).
                // Uncaught, that would crash the process inside onDestroy.
                // The stop was already reported above, and the watchdog keeps
                // checking until the app is opened again.
                android.util.Log.w(LOG_TAG, "[FallGuard] restart refused: ${e.javaClass.simpleName}")
            }
        } else {
            // Explicit stop (logout): drop the in-memory credentials too, so
            // no post can fire afterwards with a discarded token. The
            // encrypted store is cleared by MainActivity.stopService.
            authToken = null
            apiBaseUrl = null
        }
        stoppingIntentionally = false
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
