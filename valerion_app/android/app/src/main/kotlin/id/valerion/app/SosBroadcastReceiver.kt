package id.valerion.app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import com.google.android.gms.location.LocationServices
import com.google.android.gms.tasks.Tasks
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * One-tap SOS, deliberately WITHOUT confirmation (FR-17): "...tanpa harus
 * membuka kunci perangkat atau menavigasi ke dalam aplikasi — mengantisipasi
 * kondisi kehilangan kontrol motorik halus yang mendahului sinkop." A
 * confirmation step here would defeat the point of this entry point — that
 * is what distinguishes it from the in-app SOS button, which does have a
 * 15 s countdown + cancel (home_screen.dart::_confirmAndSendSos).
 *
 * Triggered from two places, same receiver: the home-screen widget
 * (SosWidgetProvider) and the FallGuardService persistent-notification
 * action. Runs entirely native — never touches the Flutter engine, so it
 * still works if the app process has been killed.
 */
class SosBroadcastReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_WIDGET_SOS = "id.valerion.app.ACTION_WIDGET_SOS"
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_WIDGET_SOS) return

        val prefs = try {
            FallGuardService.credentialPrefs(context)
        } catch (e: Exception) {
            toast(context, "SOS gagal: kredensial tidak terbaca. Buka app lalu coba lagi.")
            return
        }
        val token = prefs.getString("auth_token", null)
        val baseUrl = prefs.getString("api_base_url", null)
        if (token == null || baseUrl == null) {
            toast(context, "SOS gagal: belum login. Buka app lalu login ulang.")
            return
        }

        toast(context, "Mengirim SOS...")

        Executors.newSingleThreadExecutor().execute {
            // Last known location only — cached, instant. A fresh GPS fix
            // would defeat "satu ketukan, secepat mungkin"; sending with no
            // location at all is now a valid SOS payload (B3 — see
            // reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md),
            // so a missing/denied/cold fix never blocks this.
            var lat: Double? = null
            var lng: Double? = null
            try {
                val location = Tasks.await(
                    LocationServices.getFusedLocationProviderClient(context).lastLocation,
                    3, TimeUnit.SECONDS
                )
                lat = location?.latitude
                lng = location?.longitude
            } catch (e: Exception) {
                // No cached fix in time, or permission denied — send without it.
            }

            val battery = try {
                val bm = context.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
                bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
                    ?.takeIf { it in 0..100 }
            } catch (e: Exception) {
                null
            }

            val body = buildString {
                append("{\"source\":\"sos_manual\"")
                if (lat != null && lng != null) append(",\"latitude\":$lat,\"longitude\":$lng")
                if (battery != null) append(",\"battery_level\":$battery")
                append("}")
            }

            var connection: HttpURLConnection? = null
            var delivered = false
            try {
                connection = (URL("$baseUrl/api/v1/emergency/sos").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("Authorization", "Bearer $token")
                    connectTimeout = 10_000
                    readTimeout = 10_000
                    doOutput = true
                }
                OutputStreamWriter(connection.outputStream).use { it.write(body); it.flush() }
                delivered = connection.responseCode in 200..299
            } catch (e: Exception) {
                // Network/timeout failure — delivered stays false.
            } finally {
                connection?.disconnect()
            }

            toast(
                context,
                if (delivered) "SOS terkirim ke Guardian."
                else "SOS GAGAL terkirim — buka app untuk coba lagi."
            )
        }
    }

    private fun toast(context: Context, message: String) {
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(context, message, Toast.LENGTH_LONG).show()
        }
    }
}
