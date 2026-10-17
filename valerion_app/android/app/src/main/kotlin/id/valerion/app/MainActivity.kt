package id.valerion.app

import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "valerion/fall_guard"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Binds the sensor EventChannel to this engine as well as storing it.
        FallGuardService.attachEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "persistCredentials" -> {
                    // Called on every login/token refresh (auth_provider.dart),
                    // independent of FallGuard's own start/stop lifecycle — the
                    // SOS Widget/lock-screen action (FR-17, SosBroadcastReceiver)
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
        try {
            FallGuardService.credentialPrefs(this).edit()
                .putString("auth_token", token)
                .putString("api_base_url", baseUrl)
                .apply()
        } catch (e: Exception) {
            // Best-effort: in-memory vars (set separately by callers that
            // have them, e.g. FallGuardService.authToken) still work until
            // the next process death.
        }
    }
}
