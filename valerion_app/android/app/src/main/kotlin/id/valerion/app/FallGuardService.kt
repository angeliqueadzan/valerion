package id.valerion.app

import android.Manifest
import android.app.Notification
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

        internal var flutterEngine: FlutterEngine? = null
        private var sensorEventSink: EventChannel.EventSink? = null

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
        private var lastAuthFailureAt = 0L

        // Sampling periods in microseconds (SensorManager takes µs, not Hz).
        // Matches the FallGuard spec: 50 Hz moving, 10 Hz still, 5 Hz at night.
        private const val RATE_MOVING_US = 20_000    // 50 Hz
        private const val RATE_STILL_US = 100_000    // 10 Hz
        private const val RATE_NIGHT_US = 200_000    // 5 Hz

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
                }

                override fun onCancel(arguments: Any?) {
                    sensorEventSink = null
                }
            })
        }

        internal fun markStopping() {
            stoppingIntentionally = true
        }

        /**
         * Encrypted store for the JWT + API base URL handed down by Dart.
         * The in-memory companion vars die with the process, but a
         * START_STICKY restart recreates the service WITHOUT a fresh
         * startService() call — [sendLocationToBackend] falls back to these
         * persisted values so background GPS posts survive process death.
         * Cleared on explicit stop (logout).
         */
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

    private var samplingRate = RATE_MOVING_US

    private val locationClient: FusedLocationProviderClient by lazy {
        LocationServices.getFusedLocationProviderClient(this)
    }

    // Poll GPS every 3 minutes (spec allows 1-5 minutes), with 1 minute as the
    // fastest the system may deliver an update.
    private val locationRequest: LocationRequest = LocationRequest.Builder(
        Priority.PRIORITY_BALANCED_POWER_ACCURACY,
        3 * 60 * 1000L
    ).setMinUpdateIntervalMillis(60 * 1000L).build()

    private val locationCallback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            result.lastLocation?.let { location ->
                sendLocationToBackend(location.latitude, location.longitude)
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        serviceRunning = true

        createNotificationChannel()

        sensorManager = getSystemService(SENSOR_SERVICE) as SensorManager
        accelerometer = sensorManager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        gyroscope = sensorManager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
        powerManager = getSystemService(POWER_SERVICE) as PowerManager

        wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "Valerion:FallGuardWakeLock"
        ).also { it.acquire() }

        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION or ServiceInfo.FOREGROUND_SERVICE_TYPE_HEALTH
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        registerSensors()
        startLocationUpdates()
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
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Valerion FallGuard Aktif")
            .setContentText("Memantau pergerakan Anda")
            .setSmallIcon(android.R.drawable.ic_menu_compass)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setOngoing(true)
            .setSilent(true)
            .build()
    }

    private fun registerSensors() {
        accelerometer?.let { sensorManager.registerListener(this, it, samplingRate) }
        gyroscope?.let { sensorManager.registerListener(this, it, samplingRate) }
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

    private fun sendLocationToBackend(latitude: Double, longitude: Double) {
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
                connection = (URL("$b/heart-warrior/location").openConnection() as HttpURLConnection).apply {
                    requestMethod = "PATCH"
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Authorization", "Bearer $t")
                    connectTimeout = 15_000
                    readTimeout = 15_000
                    doOutput = true
                }
                OutputStreamWriter(connection.outputStream).use { writer ->
                    writer.write("{\"latitude\":$latitude,\"longitude\":$longitude}")
                    writer.flush()
                }
                val code = connection.responseCode
                if (code == 401 || code == 403) {
                    lastAuthFailureAt = System.currentTimeMillis()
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

                // Adaptive sampling based on movement and time of day.
                // Still = near 1 G (device at rest under gravity), mirroring
                // the Dart stillness floor |M-1| <= 0.3 G.
                val hour = java.util.Calendar.getInstance().get(java.util.Calendar.HOUR_OF_DAY)
                val newRate = when {
                    hour >= 22 || hour < 6 -> RATE_NIGHT_US
                    kotlin.math.abs(magnitudeG - 1.0) <= 0.3 -> RATE_STILL_US
                    else -> RATE_MOVING_US
                }
                if (newRate != samplingRate) {
                    samplingRate = newRate
                    sensorManager.unregisterListener(this)
                    registerSensors()
                }
            }
            Sensor.TYPE_GYROSCOPE -> {
                data["type"] = "gyroscope"
                data["x"] = event.values[0]
                data["y"] = event.values[1]
                data["z"] = event.values[2]
            }
        }

        sensorEventSink?.success(data)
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

        // Restart the service if the system killed it (FR-16), but not when the
        // user stopped it deliberately — otherwise stopService() can never win.
        if (!stoppingIntentionally) {
            val restartIntent = Intent(this, FallGuardService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(restartIntent)
            } else {
                startService(restartIntent)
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
