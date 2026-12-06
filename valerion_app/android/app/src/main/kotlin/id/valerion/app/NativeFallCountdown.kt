package id.valerion.app

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.widget.Toast
import java.time.Instant
import java.util.concurrent.Executors
import kotlin.math.ceil

/**
 * Native owner of the 15 s fall countdown while the Flutter engine is gone
 * (D9). Mirrors fall_guard_provider.dart::_beginCountdown / cancelCountdown /
 * sendNow: alarm + vibration + full-screen alert, CANCEL aborts and logs
 * /emergency/fall-cancelled, expiry sends the Red Alert SOS
 * (source=fall_detected, which is what makes the backend write fall_events).
 *
 * Exactly one owner at a time: if the user opens the app mid-countdown, Dart
 * calls [adopt], this side stops without sending, and Dart runs the remainder.
 * All entry points run on the main looper (sensor callbacks, MethodChannel,
 * BroadcastReceiver), so [active]/[dispatched] need no locking.
 */
class NativeFallCountdown(
    private val context: Context,
    private val onFinished: () -> Unit,
) {
    companion object {
        /** Same as FallGuardProvider.countdownSeconds. */
        const val COUNTDOWN_SECONDS = 15
        private const val SOS_ATTEMPTS = 3
        private const val SOS_RETRY_DELAY_MS = 5_000L
    }

    private val handler = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var ringtone: Ringtone? = null
    private var siren: MediaPlayer? = null

    private var active = false
    private var dispatched = false
    private var detectedAtWallMs = 0L
    private var deadlineElapsedMs = 0L
    private val expiryTask = Runnable { expire() }

    fun isActive() = active

    fun start(detectedAtWallMs: Long) {
        if (active) return
        active = true
        dispatched = false
        this.detectedAtWallMs = detectedAtWallMs
        deadlineElapsedMs = SystemClock.elapsedRealtime() + COUNTDOWN_SECONDS * 1000L

        FallGuardService.showFallAlert(context, withCancelAction = true, remainingSeconds = COUNTDOWN_SECONDS)
        startAlarm()
        handler.postDelayed(expiryTask, COUNTDOWN_SECONDS * 1000L)
    }

    /**
     * User pressed "SAYA BAIK-BAIK SAJA". No-op once the SOS is already going
     * out (F2). Returns whether the countdown was actually cancelled.
     */
    fun cancelByUser(): Boolean {
        if (!active || dispatched) return false
        val detectedAt = detectedAtWallMs
        stopAll()
        worker.execute {
            NativeSosClient.sendFallCancelled(context, Instant.ofEpochMilli(detectedAt).toString())
        }
        return true
    }

    /** "KIRIM SOS SEKARANG" on the native alert screen: expire now. */
    fun sendNow() {
        if (!active || dispatched) return
        handler.removeCallbacks(expiryTask)
        expire()
    }

    /**
     * Dart came up mid-countdown. Stops this side WITHOUT sending and returns
     * what Dart needs to continue, or null when nothing is adoptable (idle, or
     * the SOS is already dispatching — Dart must not start a second one).
     */
    fun adopt(): Map<String, Any>? {
        if (!active || dispatched) return null
        val remainingMs = deadlineElapsedMs - SystemClock.elapsedRealtime()
        val remainingSec = ceil(remainingMs / 1000.0).toInt().coerceIn(1, COUNTDOWN_SECONDS)
        val detectedAt = detectedAtWallMs
        stopAll()
        return mapOf("remainingSeconds" to remainingSec, "detectedAtMs" to detectedAt)
    }

    /** Service teardown: silence everything, send nothing. In-flight SOS finishes. */
    fun shutdown() {
        if (active && !dispatched) stopAll()
        worker.shutdown()
    }

    private fun expire() {
        if (!active || dispatched) return
        dispatched = true
        // NFR-02 measurement marker (K-09), same format as the Dart side
        // (fall_guard_provider.dart::sendNow). No patient data.
        android.util.Log.i(
            "FallGuard",
            "[NFR02] t0_sos_confirmed epoch_ms=${System.currentTimeMillis()} detector=native"
        )
        stopAlarm()
        worker.execute {
            var result = NativeSosClient.Result.FAILED
            // 5e/S-4: ONE dedupe id for the whole retry loop — the three
            // attempts are the same logical alert, and the backend's
            // (heart_warrior_id, client_event_id) dedupe absorbs attempts
            // that race with an already-delivered one instead of
            // double-alerting the Guardian.
            val clientEventId = NativeSosClient.newClientEventId()
            for (attempt in 1..SOS_ATTEMPTS) {
                result = NativeSosClient.sendSos(context, "fall_detected", clientEventId)
                if (result != NativeSosClient.Result.FAILED) break
                if (attempt < SOS_ATTEMPTS) Thread.sleep(SOS_RETRY_DELAY_MS)
            }
            handler.post {
                toast(
                    when (result) {
                        NativeSosClient.Result.DELIVERED -> "SOS jatuh terkirim ke Guardian."
                        NativeSosClient.Result.NO_CREDENTIALS ->
                            "SOS jatuh GAGAL: belum login. Buka app lalu login ulang."
                        NativeSosClient.Result.FAILED ->
                            "SOS jatuh GAGAL terkirim — buka app untuk coba lagi."
                    }
                )
                stopAll()
            }
        }
    }

    private fun stopAll() {
        handler.removeCallbacks(expiryTask)
        stopAlarm()
        FallGuardService.dismissFallAlert(context)
        active = false
        dispatched = false
        onFinished()
    }

    private fun startAlarm() {
        // The fall alarm ignores the app's Silent Mode (FR-04, FR-16).
        playRingtone()
        try {
            vibrator()?.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 500, 200, 500), 0))
        } catch (e: Exception) {
            // No vibrator — audio alone is fine.
        }
    }

    /**
     * Same siren as the Dart path (assets/audio/fall_alarm.wav, copied to
     * res/raw because Flutter assets are not reachable as a resource). Before
     * 2026-11-27 this played the device's default alarm tone, which on the A26
     * is a soft xylophone: the HW did not recognise it as an emergency.
     * The default tone stays as the fallback if the siren cannot play.
     */
    private fun playRingtone() {
        try {
            siren = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM) // phone silent/vibrate does not mute it
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                )
                context.resources.openRawResourceFd(R.raw.fall_alarm).use {
                    setDataSource(it.fileDescriptor, it.startOffset, it.length)
                }
                isLooping = true
                prepare()
                start()
            }
            return
        } catch (e: Exception) {
            android.util.Log.w("FallGuard", "siren failed, using default alarm tone: ${e.javaClass.simpleName}")
            releaseSiren()
        }
        try {
            val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            ringtone = RingtoneManager.getRingtone(context, uri)?.apply {
                audioAttributes = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM) // bypasses Silent Mode, like FallAlarmService
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) isLooping = true
                play()
            }
        } catch (e: Exception) {
            // Best-effort: the full-screen alert still shows.
        }
    }

    private fun releaseSiren() {
        try { siren?.stop() } catch (e: Exception) {}
        try { siren?.release() } catch (e: Exception) {}
        siren = null
    }

    private fun stopAlarm() {
        releaseSiren()
        try { ringtone?.stop() } catch (e: Exception) {}
        ringtone = null
        try { vibrator()?.cancel() } catch (e: Exception) {}
    }

    private fun vibrator(): Vibrator? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }

    private fun toast(message: String) {
        Toast.makeText(context, message, Toast.LENGTH_LONG).show()
    }
}
