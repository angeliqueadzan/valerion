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
                "startService" -> {
                    // Dart hands down the JWT + API base URL so the service can
                    // post location updates while the app is backgrounded.
                    val token = call.argument<String>("authToken")
                    val baseUrl = call.argument<String>("baseUrl")
                    FallGuardService.authToken = token
                    FallGuardService.apiBaseUrl = baseUrl

                    // Persist for START_STICKY restarts: after process death
                    // the service restarts without this call, and reads the
                    // credentials back from the encrypted store instead.
                    try {
                        FallGuardService.credentialPrefs(this).edit()
                            .putString("auth_token", token)
                            .putString("api_base_url", baseUrl)
                            .apply()
                    } catch (e: Exception) {
                        // Best-effort: in-memory vars above still work until
                        // the next process death.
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
        FallGuardService.flutterEngine = null
        super.onDestroy()
    }
}
