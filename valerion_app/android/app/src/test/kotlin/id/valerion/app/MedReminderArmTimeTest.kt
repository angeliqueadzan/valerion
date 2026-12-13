package id.valerion.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** BT-07: a re-sync must not push a due, undelivered reminder to tomorrow. */
class MedReminderArmTimeTest {
    private val due = 1_000_000_000L
    private val tomorrow = due + 86_400_000L

    private fun armTime(previous: Long, lastFired: Long, now: Long, next: Long = tomorrow) =
        MedReminderScheduler.armTime(next, previous, lastFired, now)

    @Test
    fun syncJustAfterDueFiresNow() {
        assertEquals(due + 400, armTime(previous = due, lastFired = 0, now = due + 400))
    }

    @Test
    fun alreadyFiredSlotMovesToTomorrow() {
        assertEquals(tomorrow, armTime(previous = due, lastFired = due, now = due + 400))
    }

    @Test
    fun longMissedSlotIsNotReplayed() {
        assertEquals(tomorrow, armTime(previous = due, lastFired = 0, now = due + 600_000))
    }

    @Test
    fun postponedAlarmSurvivesSync() {
        val now = due + 10_000
        assertEquals(now + 50_000, armTime(previous = now + 50_000, lastFired = 0, now = now))
    }

    @Test
    fun newSlotUsesNextOccurrence() {
        assertEquals(tomorrow, armTime(previous = 0, lastFired = 0, now = due))
    }

    @Test
    fun farFutureLeftoverIsIgnored() {
        assertEquals(due, armTime(previous = tomorrow, lastFired = 0, now = due - 3_600_000, next = due))
    }

    @Test
    fun snoozeRemindsEveryTenMinutesThreeTimes() {
        for (used in 0 until 3) {
            assertEquals(due + 600_000, MedReminderScheduler.snoozeUntil(used, due))
        }
        assertNull(MedReminderScheduler.snoozeUntil(3, due))
    }

    @Test
    fun slotKeyBucketsToMinute() {
        assertEquals(
            MedReminderScheduler.slotKey("sched-1", 1_700_000_040L),
            MedReminderScheduler.slotKey("sched-1", 1_700_000_099L),
        )
    }

    @Test
    fun mergeHandledPrunesExpiredAndRecoversFromCorruptData() {
        val now = 1_000_000_000_000L
        val freshTs = now - 60_000L
        val staleTs = now - (49L * 3600L * 1000L)
        val raw = "fresh|1\t$freshTs\nstale|2\t$staleTs\n"

        val merged = MedReminderScheduler.mergeHandledEntries(raw, "new|3", now)
        assertTrue(merged.containsKey("fresh|1"))
        assertFalse(merged.containsKey("stale|2"))
        assertEquals(now, merged["new|3"])

        val encoded = MedReminderScheduler.encodeHandledEntries(merged)
        val roundTrip = MedReminderScheduler.mergeHandledEntries(encoded, null, now)
        assertEquals(merged, roundTrip)

        val recovered = MedReminderScheduler.mergeHandledEntries("corrupt-line\n\t123", "new|4", now)
        assertEquals(1, recovered.size)
        assertTrue(recovered.containsKey("new|4"))
    }
}
