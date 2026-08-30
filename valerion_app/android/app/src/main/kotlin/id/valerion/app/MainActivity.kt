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
                    FallGuardService.authToken = call.argument<String>("authToken")
                    FallGuardService.apiBaseUrl = call.argument<String>("baseUrl")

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
                    val intent = Intent(this, FallGuardService::class.java)
                    stopService(intent)
                    result.success(true)
                }
                "isServiceRunning" -> {
                    result.success(FallGuardService.flutterEngine != null)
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
