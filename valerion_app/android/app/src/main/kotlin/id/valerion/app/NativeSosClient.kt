package id.valerion.app

import android.content.Context
import android.os.BatteryManager
import com.google.android.gms.location.LocationServices
import com.google.android.gms.tasks.Tasks
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.TimeUnit

/**
 * Native, Flutter-free calls to the emergency API, shared by the one-tap SOS
 * receiver (FR-06) and the FallGuard native fallback (D9). Everything here
 * blocks: call from a worker thread, never the main looper.
 */
object NativeSosClient {
    enum class Result { DELIVERED, FAILED, NO_CREDENTIALS }

    private fun credentials(context: Context): Pair<String, String>? = try {
        val prefs = FallGuardService.credentialPrefs(context)
        val token = prefs.getString("auth_token", null)
        val baseUrl = prefs.getString("api_base_url", null)
        if (token != null && baseUrl != null) token to baseUrl else null
    } catch (e: Exception) {
        null
    }

    /**
     * POST /emergency/sos. Last known location only (cached, 3 s ceiling): a
     * cold fix must never delay an SOS, and a GPS-less payload is valid (B3).
     * [source] must be one of the backend enum values (sos_manual, fall_detected).
     *
     * 5e/S-4: [clientEventId] is the logical-alert dedupe id — callers that
     * RETRY the same alert (NativeFallCountdown's 3-attempt loop) MUST pass
     * the same id on every attempt so the backend's
     * (heart_warrior_id, client_event_id) dedupe absorbs them; a caller that
     * sends a NEW alert relies on the default (one call = one fresh id).
     */
    fun sendSos(
        context: Context,
        source: String,
        clientEventId: String = newClientEventId(),
    ): Result {
        val (token, baseUrl) = credentials(context) ?: return Result.NO_CREDENTIALS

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
            bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)?.takeIf { it in 0..100 }
        } catch (e: Exception) {
            null
        }

        val body = buildString {
            append("{\"source\":\"").append(source).append("\"")
            // UUID characters (hex + dashes) are JSON-safe, no escaping needed.
            append(",\"client_event_id\":\"").append(clientEventId).append("\"")
            if (lat != null && lng != null) append(",\"latitude\":$lat,\"longitude\":$lng")
            if (battery != null) append(",\"battery_level\":$battery")
            append("}")
        }
        return if (post(baseUrl, token, "/api/v1/emergency/sos", body)) Result.DELIVERED
        else Result.FAILED
    }

    /**
     * 5e/S-4: one opaque dedupe id per LOGICAL alert. Retry loops that resend
     * the same alert must mint the id once and reuse it; one-shot senders use
     * the [sendSos] default instead.
     */
    fun newClientEventId(): String = java.util.UUID.randomUUID().toString()

    /** POST /emergency/fall-cancelled — feeds the Guardian activity feed. Best-effort. */
    fun sendFallCancelled(context: Context, detectedAtIso: String): Boolean {
        val (token, baseUrl) = credentials(context) ?: return false
        return post(baseUrl, token, "/api/v1/emergency/fall-cancelled",
            "{\"detected_at\":\"$detectedAtIso\"}")
    }

    /**
     * POST /emergency/monitoring-stopped (FR-26): the FallGuard service
     * stopped without a logout. No body — the backend identifies the Heart
     * Warrior from the JWT. Returns false when there are no credentials or
     * the call fails (including an expired JWT while the app is dead: the
     * silent refresh lives in Dart and cannot run here).
     */
    fun sendMonitoringStopped(context: Context): Boolean {
        val (token, baseUrl) = credentials(context) ?: return false
        return post(baseUrl, token, "/api/v1/emergency/monitoring-stopped", "{}")
    }

    /**
     * POST /emergency/status-notice: a calm "good to know" push to the Guardian
     * (the patient turned location off; logout is reported from Dart). [kind]
     * is a backend enum value ("logout" or "location_off"). Best-effort: false
     * when there are no credentials or the call fails.
     */
    fun sendStatusNotice(context: Context, kind: String): Boolean {
        val (token, baseUrl) = credentials(context) ?: run {
            android.util.Log.d("NativeSosClient", "status notice '$kind': no stored credentials")
            return false
        }
        return post(baseUrl, token, "/api/v1/emergency/status-notice", "{\"kind\":\"$kind\"}")
    }

    private fun post(baseUrl: String, token: String, path: String, body: String): Boolean {
        var connection: HttpURLConnection? = null
        return try {
            connection = (URL("$baseUrl$path").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Authorization", "Bearer $token")
                connectTimeout = 10_000
                readTimeout = 10_000
                doOutput = true
            }
            OutputStreamWriter(connection.outputStream).use { it.write(body); it.flush() }
            val code = connection.responseCode
            if (code !in 200..299) {
                android.util.Log.w("NativeSosClient", "POST $path -> HTTP $code")
            }
            code in 200..299
        } catch (e: Exception) {
            // Path and exception type only: never the token, body or full URL.
            android.util.Log.w("NativeSosClient", "POST $path failed: ${e.javaClass.simpleName}")
            false
        } finally {
            connection?.disconnect()
        }
    }
}
