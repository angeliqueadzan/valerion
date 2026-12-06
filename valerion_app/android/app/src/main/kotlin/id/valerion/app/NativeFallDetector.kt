package id.valerion.app

import kotlin.math.abs
import kotlin.math.sqrt

/**
 * Kotlin port of the FallGuard threshold state machine, used ONLY while the
 * Flutter engine is gone (D9): once the OS kills the Dart process, the Dart
 * detector in fall_guard_provider.dart stops seeing samples, so a fall would
 * go undetected. FallGuardService feeds this class instead in that window.
 *
 * PARITY CONTRACT — must stay bit-for-bit equivalent to:
 *   - fall_detection/fall_detector.dart  (impact 2.5 G, stillness 0.3 G,
 *     gyro gate 1.5 rad/s, g = 9.80665, fail-open on null gyro)
 *   - fall_guard_provider.dart::_processAccelSample (stillness window 10 s,
 *     post-impact settle grace 800 ms, reset on movement inside the window)
 * The constants are Bab 3/Bab 4 experimental variables. If Dart changes, this
 * file changes in the same commit, otherwise native and Dart arms of the
 * evaluation are confounded.
 *
 * No Android imports on purpose: time and timers are injected so the logic is
 * JVM-testable. Not thread-safe; callers run it on the main looper only.
 */
class NativeFallDetector(
    private val clockMs: () -> Long,
    private val scheduler: Scheduler,
    private val onFallSuspected: (detectedAtMs: Long) -> Unit,
    private val impactThresholdG: Double = IMPACT_THRESHOLD_G,
    /** Optional free-fall pre-phase gate, default OFF (FreeFallTracker). */
    private val freeFallGateEnabled: () -> Boolean = { false },
) {
    interface Scheduler {
        /** Runs [task] once after [delayMs]; returns a handle for [cancel]. */
        fun schedule(delayMs: Long, task: () -> Unit): Any
        fun cancel(handle: Any)
    }

    companion object {
        const val IMPACT_THRESHOLD_G = 2.5
        const val STILLNESS_THRESHOLD_G = 0.3
        const val GYRO_CONFIRM_THRESHOLD_RAD_PER_SEC = 1.5
        const val STILLNESS_DURATION_MS = 10_000L
        const val POST_IMPACT_SETTLE_GRACE_MS = 800L
        const val EARTH_GRAVITY = 9.80665
    }

    private var impactSeen = false
    private var fallSuspected = false
    private var impactAtMs = 0L
    private var stillnessTimer: Any? = null

    // Latest gyro reading; null until the first sample (gate fails open, as in Dart).
    private var gx = 0.0
    private var gy = 0.0
    private var gz = 0.0
    private var hasGyro = false

    fun onGyro(x: Float, y: Float, z: Float) {
        gx = x.toDouble(); gy = y.toDouble(); gz = z.toDouble()
        hasGyro = true
    }

    private val freeFall = FreeFallTracker()

    fun onAccel(x: Float, y: Float, z: Float) {
        val magnitudeG = sqrt((x * x + y * y + z * z).toDouble()) / EARTH_GRAVITY
        val now = clockMs()
        // Asked before this sample is added, exactly like the Dart provider.
        val freeFallSeen = freeFall.confirmsImpact(now)
        freeFall.add(now, magnitudeG)

        if (!impactSeen && magnitudeG >= impactThresholdG) {
            if (!gyroConfirmsImpact()) return // low rotation: not a fall
            if (freeFallGateEnabled() && !freeFallSeen) return // set down, not a fall
            impactSeen = true
            impactAtMs = clockMs()
            stillnessTimer?.let(scheduler::cancel)
            stillnessTimer = scheduler.schedule(STILLNESS_DURATION_MS) {
                if (impactSeen && !fallSuspected) {
                    fallSuspected = true
                    onFallSuspected(impactAtMs)
                }
            }
            return
        }

        if (impactSeen && !fallSuspected) {
            val sinceImpact = clockMs() - impactAtMs
            if (sinceImpact < POST_IMPACT_SETTLE_GRACE_MS) return
            val movingG = abs(magnitudeG - 1.0)
            if (movingG > STILLNESS_THRESHOLD_G && sinceImpact < STILLNESS_DURATION_MS) {
                resetImpact()
            }
        }
    }

    private fun gyroConfirmsImpact(): Boolean {
        if (!hasGyro) return true
        return sqrt(gx * gx + gy * gy + gz * gz) >= GYRO_CONFIRM_THRESHOLD_RAD_PER_SEC
    }

    private fun resetImpact() {
        impactSeen = false
        stillnessTimer?.let(scheduler::cancel)
        stillnessTimer = null
    }

    /** Back to idle: after a countdown ends (cancel/SOS), or when Dart takes over. */
    fun reset() {
        fallSuspected = false
        resetImpact()
    }
}

/**
 * Kotlin port of fall_detector.dart::FreeFallTracker (problem 3, 2026-11-27).
 * Same defaults and the same update rule; see the Dart KDoc for the physics
 * and the missed-slow-fall risk. O(1) per sample.
 */
class FreeFallTracker(
    private val thresholdG: Double = THRESHOLD_G,
    private val minDurationMs: Long = MIN_DURATION_MS,
    private val lookbackMs: Long = LOOKBACK_MS,
    private val maxGapMs: Long = MAX_GAP_MS,
) {
    companion object {
        const val THRESHOLD_G = 0.6
        const val MIN_DURATION_MS = 200L
        const val LOOKBACK_MS = 1000L
        const val MAX_GAP_MS = 60L
    }

    private var runStartMs: Long? = null
    private var lastBelowMs: Long? = null
    private var qualifiedEndMs: Long? = null

    fun add(tMs: Long, magnitudeG: Double) {
        if (magnitudeG > thresholdG) return
        val last = lastBelowMs
        if (runStartMs == null || last == null || tMs - last > maxGapMs) runStartMs = tMs
        lastBelowMs = tMs
        if (tMs - runStartMs!! >= minDurationMs) qualifiedEndMs = tMs
    }

    fun confirmsImpact(impactMs: Long): Boolean {
        val end = qualifiedEndMs ?: return false
        return impactMs - end <= lookbackMs
    }

    fun reset() {
        runStartMs = null
        lastBelowMs = null
        qualifiedEndMs = null
    }
}
