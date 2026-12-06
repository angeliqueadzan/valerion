package id.valerion.app

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/**
 * K-06: Kotlin half of the Dart<->Kotlin fall-detector parity check.
 *
 * Replays the SAME recorded traces the Dart test reads
 * (valerion_app/test/fixtures/fall_traces, see its README) through the real
 * [NativeFallDetector] and compares each episode's verdict with the same
 * expected.json. Nothing is copied into Kotlin: one set of recordings, two
 * implementations.
 *
 * There are no recordings yet, so [recordedTracesMatchExpectedVerdicts] is
 * currently SKIPPED (JUnit assumption). That is intended. Never add synthetic
 * CSVs to make it run.
 *
 * Run: cd valerion_app/android && ./gradlew :app:testDebugUnitTest
 *
 * How a trace is replayed here: the detector keeps the LAST gyro reading,
 * exactly as it does on a device where gyro and accel arrive as separate
 * events, and applies its 800 ms post-impact settle grace. Both match
 * fall_trace.dart::predictFall since Replay A (2026-11-16), which added the
 * grace and the last-received-gyro rule to the Dart replay; the two verdicts
 * are expected to agree on every episode.
 */
class NativeFallDetectorParityTest {

    private data class Sample(
        val t: Long, val ax: Float, val ay: Float, val az: Float,
        val gx: Float?, val gy: Float?, val gz: Float?
    )

    private data class Episode(val label: String, val samples: MutableList<Sample>)

    /** Virtual time + timers, so 10 s of stillness replays instantly. */
    private class FakeScheduler : NativeFallDetector.Scheduler {
        var nowMs = 0L
        var scheduledEver = false
        private val tasks = mutableListOf<Pair<Long, () -> Unit>>()

        override fun schedule(delayMs: Long, task: () -> Unit): Any {
            scheduledEver = true
            val entry = (nowMs + delayMs) to task
            tasks.add(entry)
            return entry
        }

        override fun cancel(handle: Any) {
            tasks.remove(handle)
        }

        /** Advances to [t] and runs every timer that has come due by then. */
        fun advanceTo(t: Long) {
            nowMs = t
            val due = tasks.filter { it.first <= t }.sortedBy { it.first }
            tasks.removeAll(due)
            due.forEach { it.second() }
        }
    }

    /**
     * Same verdicts as fall_trace.dart::verdictFor. "Impact seen" is read off
     * the detector's own behaviour: it schedules its stillness timer exactly
     * when it accepts an impact.
     */
    private fun verdict(ep: Episode, freeFallGate: Boolean = false): String {
        val scheduler = FakeScheduler()
        var confirmed = false
        val detector = NativeFallDetector(
            clockMs = { scheduler.nowMs },
            scheduler = scheduler,
            onFallSuspected = { confirmed = true },
            freeFallGateEnabled = { freeFallGate },
        )
        for (s in ep.samples) {
            scheduler.advanceTo(s.t)
            if (s.gx != null && s.gy != null && s.gz != null) detector.onGyro(s.gx, s.gy, s.gz)
            detector.onAccel(s.ax, s.ay, s.az)
        }
        return when {
            confirmed -> "confirmed"
            scheduler.scheduledEver -> "impact_no_stillness"
            else -> "no_impact"
        }
    }

    /** Minimal reader for the fixed schema; mirrors fall_trace.dart::loadCsv. */
    private fun loadCsv(file: File): List<Episode> {
        val lines = file.readLines()
        require(lines.isNotEmpty()) { "empty CSV: ${file.path}" }
        val header = lines.first().split(",").map { it.trim() }
        val want = listOf("timestamp_ms", "ax", "ay", "az", "gx", "gy", "gz", "label")
        require(header.take(want.size) == want) { "bad header — expected ${want.joinToString(",")}" }

        val episodes = mutableListOf<Episode>()
        for (line in lines.drop(1)) {
            if (line.isBlank()) continue
            val c = line.split(",")
            if (c.size < 8) continue
            val t = c[0].trim().toLongOrNull() ?: continue
            val ax = c[1].trim().toFloatOrNull() ?: continue
            val ay = c[2].trim().toFloatOrNull() ?: continue
            val az = c[3].trim().toFloatOrNull() ?: continue
            val sample = Sample(
                t, ax, ay, az,
                c[4].trim().toFloatOrNull(), c[5].trim().toFloatOrNull(), c[6].trim().toFloatOrNull()
            )
            val label = c[7].trim().lowercase()
            if (episodes.isEmpty() || episodes.last().label != label) {
                episodes.add(Episode(label, mutableListOf(sample)))
            } else {
                episodes.last().samples.add(sample)
            }
        }
        return episodes
    }

    /**
     * Reads `{"file.csv": [{"label": "...", "verdict": "..."}, ...], ...}`.
     * A tiny pattern match instead of a JSON library: org.json is only a stub
     * in JVM unit tests, and a JSON dependency is not worth one flat file.
     */
    private fun loadExpected(file: File): Map<String, List<Pair<String, String>>> {
        val text = file.readText()
        val perFile = Regex("\"([^\"]+\\.csv)\"\\s*:\\s*\\[(.*?)]", RegexOption.DOT_MATCHES_ALL)
        val perEpisode = Regex(
            "\\{[^}]*\"label\"\\s*:\\s*\"([^\"]+)\"[^}]*\"verdict\"\\s*:\\s*\"([^\"]+)\"[^}]*}"
        )
        return perFile.findAll(text).associate { m ->
            m.groupValues[1] to perEpisode.findAll(m.groupValues[2])
                .map { it.groupValues[1] to it.groupValues[2] }.toList()
        }
    }

    /** JVM unit tests run with the module directory (android/app) as cwd. */
    private val fixtureDir = File("../../test/fixtures/fall_traces")

    @Test
    fun recordedTracesMatchExpectedVerdicts() {
        val expectedFile = File(fixtureDir, "expected.json")
        assumeTrue(
            "belum ada rekaman nyata: ${expectedFile.path} tidak ada. Paritas: Not measured.",
            expectedFile.exists()
        )

        val expected = loadExpected(expectedFile)
        assertTrue("expected.json tidak memuat satu pun rekaman", expected.isNotEmpty())

        for ((name, want) in expected) {
            val episodes = loadCsv(File(fixtureDir, name))
            assertEquals("$name: jumlah episode berbeda dari expected.json", want.size, episodes.size)
            episodes.forEachIndexed { i, ep ->
                val (label, expectedVerdict) = want[i]
                assertEquals("$name episode ${i + 1}: label", label, ep.label)
                // Cancelling is a user action on the countdown, not detection math.
                val mathVerdict =
                    if (expectedVerdict == "confirmed_then_cancelled") "confirmed" else expectedVerdict
                assertEquals("$name episode ${i + 1} ($label): verdict", mathVerdict, verdict(ep))
            }
        }
    }

    // --- logic checks -------------------------------------------------------
    // Hand-built numeric inputs on either side of a threshold. NOT sensor
    // recordings: they prove the replay harness above drives the detector
    // correctly, and nothing about real-world detection performance. The
    // same cases exist on the Dart side in test/fall_trace_test.dart.

    private val g = NativeFallDetector.EARTH_GRAVITY.toFloat()

    private fun s(t: Long, magnitudeG: Float, gyro: Float? = null) =
        Sample(t, 0f, 0f, magnitudeG * g, gyro, gyro?.let { 0f }, gyro?.let { 0f })

    private fun rest(from: Long, seconds: Int) =
        (0 until seconds * 50).map { s(from + it * 20L, 1.0f, 0f) }

    private fun episode(vararg parts: List<Sample>) =
        Episode("x", parts.flatMap { it }.toMutableList())

    @Test
    fun noQualifyingSample_isNoImpact() {
        assertEquals("no_impact", verdict(episode(rest(0, 3))))
    }

    @Test
    fun impactThenTenSecondsStill_isConfirmed() {
        assertEquals("confirmed", verdict(episode(listOf(s(0, 3.0f, 2f)), rest(20, 11))))
    }

    @Test
    fun impactThenMovementAfterGrace_isImpactNoStillness() {
        val ep = episode(
            listOf(s(0, 3.0f, 2f)), rest(20, 4),
            listOf(s(4020, 1.5f, 0f)), // |M-1| = 0.5 > 0.3, well past the 800 ms grace
            rest(4040, 3)
        )
        assertEquals("impact_no_stillness", verdict(ep))
    }

    @Test
    fun recordingEndsBeforeTenSeconds_isImpactNoStillness() {
        assertEquals("impact_no_stillness", verdict(episode(listOf(s(0, 3.0f, 2f)), rest(20, 9))))
    }

    @Test
    fun rotationUnderGyroGate_isNoImpact() {
        assertEquals("no_impact", verdict(episode(listOf(s(0, 3.0f, 1.49f)), rest(20, 11))))
    }

    @Test
    fun noGyroAtAll_failsOpen() {
        val still = (0 until 11 * 50).map { s(20 + it * 20L, 1.0f) }
        assertEquals("confirmed", verdict(episode(listOf(s(0, 3.0f)), still)))
    }

    /**
     * Impact followed by a bounce 200 ms later: the settle grace ignores it, so
     * the fall is confirmed. Same expectation as the matching Dart test in
     * test/fall_trace_test.dart since Replay A made predictFall apply the grace.
     */
    @Test
    fun bounceInsideSettleGrace_isStillConfirmedNatively() {
        val ep = episode(
            listOf(s(0, 3.0f, 2f)),
            listOf(s(200, 1.6f, 0f)), // bounce inside the 800 ms grace
            (0 until 11 * 50).map { s(220 + it * 20L, 1.0f, 0f) }
        )
        assertEquals("confirmed", verdict(ep))
    }

    // Free-fall gate (problem 3, 2026-11-27, default OFF). Same inputs and
    // expectations as test/free_fall_gate_test.dart on the Dart side.

    private fun freeFall(from: Long, ms: Long) =
        (0..ms step 20).map { s(from + it, 0.2f, 2f) }

    private val setDown get() = episode(rest(0, 1), listOf(s(1000, 3.0f, 2f)), rest(1020, 11))
    private val drop get() = episode(rest(0, 1), freeFall(1000, 400), listOf(s(1420, 4.0f, 2f)), rest(1440, 11))

    @Test
    fun freeFallGateOff_keepsBaseline() {
        assertEquals("confirmed", verdict(setDown))
    }

    @Test
    fun freeFallGateOn_rejectsImpactWithoutFreeFall() {
        assertEquals("no_impact", verdict(setDown, freeFallGate = true))
    }

    @Test
    fun freeFallGateOn_confirmsImpactAfterFreeFall() {
        assertEquals("confirmed", verdict(drop, freeFallGate = true))
    }

    @Test
    fun freeFallTracker_shortDropDoesNotQualify() {
        val f = FreeFallTracker()
        for (t in 0L..140L step 20) f.add(t, 0.3)
        assertEquals(false, f.confirmsImpact(160))
    }
}
