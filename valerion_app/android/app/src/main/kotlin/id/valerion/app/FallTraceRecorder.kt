package id.valerion.app

import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.SystemClock
import android.util.Log
import java.io.BufferedWriter
import java.io.File

/**
 * Debug-only sensor trace recorder (K-06), driven by [TraceControlReceiver].
 *
 * Produces exactly the CSV that `lib/fall_detection/fall_trace.dart::loadCsv`
 * and `NativeFallDetectorParityTest` replay:
 *
 *     timestamp_ms,ax,ay,az,gx,gy,gz,label
 *
 * Design decisions that make the recording usable as evidence:
 *  - One row per accelerometer sample. The gyro cells carry the last gyro
 *    reading received before that sample, because that is what both deployed
 *    detectors use at the impact moment. Writing gyro as separate rows would be
 *    dropped by the replay parser, silently disabling the gyro gate.
 *  - `timestamp_ms` is `SystemClock.elapsedRealtime()` of the sensor event:
 *    monotonic, so a clock adjustment mid-recording cannot create a negative
 *    interval. The replay only uses deltas.
 *  - `label` is HUMAN ground truth: `nonfall` by default, `fall` for
 *    [FALL_LABEL_WINDOW_MS] after [markFall]. The detector's own verdict is
 *    never used as a label; that would make it its own ground truth.
 *  - Enabled only in a debuggable build. A release APK ignores every command.
 *
 * Files land in `getExternalFilesDir(null)/fall_traces/` so they can be pulled
 * with `adb pull` and become real fixtures, never synthetic ones.
 */
object FallTraceRecorder {
    private const val TAG = "FallTrace"
    private const val FALL_LABEL_WINDOW_MS = 20_000L
    private const val FLUSH_INTERVAL_MS = 500L

    private val lock = Any()
    private var writer: BufferedWriter? = null
    private var file: File? = null
    private var fallUntilElapsedMs = 0L
    private var lastFlushElapsedMs = 0L

    // Latest gyro reading, attached to the next accelerometer row.
    private var gx: Float? = null
    private var gy: Float? = null
    private var gz: Float? = null

    fun enabled(context: Context): Boolean =
        (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    /** Starts a new file and returns its path, or null outside a debug build. */
    fun start(context: Context): String? {
        if (!enabled(context)) return null
        synchronized(lock) {
            writer?.let { return file?.absolutePath }
            // External app storage when available (adb pull without root);
            // internal storage is the fallback, not the default.
            val base = context.getExternalFilesDir(null) ?: context.filesDir
            val dir = File(base, "fall_traces")
            dir.mkdirs()
            val target = File(dir, "trace_${System.currentTimeMillis()}.csv")
            val out = target.bufferedWriter()
            out.write("timestamp_ms,ax,ay,az,gx,gy,gz,label\n")
            out.flush()
            writer = out
            file = target
            fallUntilElapsedMs = 0L
            lastFlushElapsedMs = 0L
            gx = null
            gy = null
            gz = null
            Log.i(TAG, "recording -> ${target.absolutePath}")
            return target.absolutePath
        }
    }

    /** Flushes and closes; returns the path of the file just finished. */
    fun stop(): String? {
        synchronized(lock) {
            val done = file?.absolutePath
            closeQuietly()
            if (done != null) Log.i(TAG, "stopped -> $done")
            return done
        }
    }

    /** Human ground truth: the next [FALL_LABEL_WINDOW_MS] are labelled `fall`. */
    fun markFall(): Boolean {
        synchronized(lock) {
            if (writer == null) return false
            fallUntilElapsedMs = SystemClock.elapsedRealtime() + FALL_LABEL_WINDOW_MS
            writer?.flush()
            Log.i(TAG, "marked fall for ${FALL_LABEL_WINDOW_MS}ms")
            return true
        }
    }

    fun isRecording(): Boolean = synchronized(lock) { writer != null }

    fun describe(): String = synchronized(lock) {
        "recording=${writer != null} file=${file?.absolutePath ?: "-"} " +
            "fallLabelRemainingMs=${(fallUntilElapsedMs - SystemClock.elapsedRealtime()).coerceAtLeast(0)}"
    }

    fun onGyro(x: Float, y: Float, z: Float) {
        synchronized(lock) {
            gx = x
            gy = y
            gz = z
        }
    }

    fun onAccel(timestampMs: Long, x: Float, y: Float, z: Float) {
        synchronized(lock) {
            if (writer == null) return
            val label =
                if (SystemClock.elapsedRealtime() < fallUntilElapsedMs) "fall" else "nonfall"
            appendLocked("$timestampMs,$x,$y,$z,${gx ?: ""},${gy ?: ""},${gz ?: ""},$label")
        }
    }

    private fun appendLocked(row: String) {
        val out = writer ?: return
        try {
            out.write(row)
            out.newLine()
            val now = SystemClock.elapsedRealtime()
            if (now - lastFlushElapsedMs >= FLUSH_INTERVAL_MS) {
                out.flush()
                lastFlushElapsedMs = now
            }
        } catch (e: Exception) {
            // Storage removed or full. Stop recording instead of throwing on
            // the sensor thread; the file keeps whatever reached disk.
            Log.w(TAG, "write failed, stopping: $e")
            closeQuietly()
        }
    }

    private fun closeQuietly() {
        try {
            writer?.flush()
            writer?.close()
        } catch (e: Exception) {
            // Best effort: the file is diagnostic data, not patient data.
        }
        writer = null
        file = null
        fallUntilElapsedMs = 0L
    }
}
