package id.valerion.app

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.concurrent.Executors

/** One medication schedule as the reminder needs it (no adherence history). */
data class MedReminder(
    val scheduleId: String,
    val name: String,
    val dose: String,
    val mealLabel: String,
    val times: List<String>,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", scheduleId).put("name", name).put("dose", dose)
        .put("meal_label", mealLabel).put("times", JSONArray(times))

    companion object {
        fun fromJson(o: JSONObject): MedReminder {
            val t = o.optJSONArray("times") ?: JSONArray()
            return MedReminder(
                scheduleId = o.getString("id"),
                name = o.optString("name"),
                dose = o.optString("dose"),
                mealLabel = o.optString("meal_label"),
                times = (0 until t.length()).map { t.getString(it) },
            )
        }

        /** Same wording as MedicationSchedule.mealTimingLabel (Dart). */
        fun mealLabelFor(mealTiming: String?): String = when (mealTiming) {
            "before_meal" -> "diminum sebelum makan"
            "after_meal" -> "diminum sesudah makan"
            "with_meal" -> "diminum bersama makan"
            else -> "dapat diminum kapan saja"
        }

        /** Parses GET /medications ({"data":[...]}) into reminders. */
        fun listFromApi(body: String): List<MedReminder> {
            val data = JSONObject(body).optJSONArray("data") ?: return emptyList()
            return (0 until data.length()).map { i ->
                val o = data.getJSONObject(i)
                val t = o.optJSONArray("times") ?: JSONArray()
                MedReminder(
                    scheduleId = o.getString("id"),
                    name = o.optString("medication_name"),
                    dose = o.optString("dose"),
                    mealLabel = mealLabelFor(o.optString("meal_timing")),
                    times = (0 until t.length()).map { t.getString(it) },
                )
            }
        }
    }
}

/**
 * Native owner of the medication reminder alarms (problem 2, 2026-11-27).
 *
 * Why native instead of flutter_local_notifications: at fire time the
 * reminder has to (a) open a full-screen reminder screen on the home screen /
 * another app (background activity start, "Display over other apps"),
 * (b) step aside while a fall countdown is up, and (c) be re-synced from an
 * FCM push while the Flutter engine is gone. None of that can run inside the
 * plugin's own receiver, and Dart may not be alive at fire time.
 *
 * One exact alarm per (schedule, "HH:MM") slot; each firing re-arms the same
 * slot for the next day. The schedule list is stored in the encrypted
 * credential store (medication names are health data).
 */
object MedReminderScheduler {
    private const val KEY_LIST = "med_reminders_json"
    private const val KEY_ALARM_COUNT = "med_reminders_alarm_count"
    private const val KEY_HANDLED = "med_handled_slots_json"
    const val EXTRA_SCHEDULE_ID = "schedule_id"
    const val EXTRA_TIME = "time"
    const val ACTION_FIRE = "id.valerion.app.MED_REMINDER_FIRE"
    private const val REQUEST_BASE = 40_000
    private const val POSTPONE_MS = 60_000L
    private const val HANDLED_RETENTION_MS = 48L * 3600L * 1000L

    /** "LEWATI / NANTI" reminds again after this long, at most [MAX_SNOOZES] times. */
    const val SNOOZE_MINUTES = 10
    const val MAX_SNOOZES = 3
    private const val SNOOZE_MS = SNOOZE_MINUTES * 60_000L
    private const val KEY_SNOOZE = "med_snoozed_slots_json"
    private const val SNOOZE_REQUEST_BASE = 50_000
    const val EXTRA_SNOOZE_SLOT = "snooze_slot_epoch_sec"

    /** How late a due-but-undelivered alarm is still worth firing. */
    private const val MISSED_GRACE_MS = 120_000L

    /** Canonical slot identifier shared between Kotlin and Dart. */
    fun slotKey(scheduleId: String, slotEpochSec: Long): String =
        "$scheduleId|${slotEpochSec / 60}"

    fun sync(context: Context, reminders: List<MedReminder>) {
        val prefs = FallGuardService.credentialPrefs(context)
        val alarms = context.getSystemService(AlarmManager::class.java)
        val oldCount = prefs.getInt(KEY_ALARM_COUNT, 0)
        for (i in 0 until oldCount) {
            // The action is part of PendingIntent identity: without it
            // FLAG_NO_CREATE finds nothing and the old alarm stays armed.
            PendingIntent.getBroadcast(
                context, REQUEST_BASE + i,
                Intent(context, MedReminderReceiver::class.java).apply { action = ACTION_FIRE },
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE
            )?.let { alarms.cancel(it); it.cancel() }
        }
        val now = System.currentTimeMillis()
        var index = 0
        for (r in reminders) for (t in r.times) {
            val next = nextOccurrenceMillis(t) ?: continue
            val at = armTime(
                next = next,
                previous = prefs.getLong(armedKey(r.scheduleId, t), 0L),
                lastFired = prefs.getLong(firedKey(r.scheduleId, t), 0L),
                now = now,
            )
            arm(context, REQUEST_BASE + index, r.scheduleId, t, at)
            index++
        }
        prefs.edit()
            .putString(KEY_LIST, JSONArray(reminders.map { it.toJson() }).toString())
            .putInt(KEY_ALARM_COUNT, index)
            .apply()
        android.util.Log.i("MedReminder", "synced schedules=${reminders.size} alarms=$index")
    }

    fun clear(context: Context) {
        for (key in snoozes(context).keys().asSequence().toList()) cancelSnooze(context, key)
        sync(context, emptyList())
        FallGuardService.credentialPrefs(context).edit().remove(KEY_HANDLED).apply()
    }

    /** Boot / app update: the OS dropped every alarm, re-arm from storage. */
    fun rearm(context: Context) {
        sync(context, load(context))
        val all = snoozes(context)
        for (key in all.keys()) {
            val o = all.getJSONObject(key)
            val until = o.getLong("until")
            if (until > 0) {
                armSnooze(context, key, o.getString("id"), o.getString("time"),
                    o.getLong("slot"), maxOf(until, System.currentTimeMillis()))
            }
        }
    }

    /** When to remind again after [used] earlier snoozes; null once used up. */
    fun snoozeUntil(used: Int, now: Long): Long? =
        if (used >= MAX_SNOOZES) null else now + SNOOZE_MS

    /**
     * "LEWATI / NANTI": remind the same slot again later. Returns false when
     * the reminders are used up; the slot is then marked handled.
     */
    @Synchronized
    fun snooze(context: Context, scheduleId: String, slotEpochSec: Long): Boolean {
        val key = slotKey(scheduleId, slotEpochSec)
        val used = snoozes(context).optJSONObject(key)?.optInt("used") ?: 0
        val until = snoozeUntil(used, System.currentTimeMillis())
        if (until == null) {
            markHandled(context, scheduleId, slotEpochSec)
            return false
        }
        val time = hhmm(slotEpochSec)
        saveSnooze(context, key, JSONObject()
            .put("id", scheduleId).put("time", time).put("slot", slotEpochSec)
            .put("used", used + 1).put("until", until))
        armSnooze(context, key, scheduleId, time, slotEpochSec, until)
        context.getSystemService(NotificationManager::class.java)
            .cancel(MedReminderReceiver.notificationIdFor(scheduleId, time))
        return true
    }

    /** Slots waiting for their next reminder: the in-app pop-up stays away. */
    fun snoozedKeys(context: Context, now: Long = System.currentTimeMillis()): List<String> {
        val all = snoozes(context)
        return all.keys().asSequence().filter { all.getJSONObject(it).getLong("until") > now }.toList()
    }

    /** The snooze alarm was delivered: keep the count, drop the pending time. */
    @Synchronized
    fun snoozeFired(context: Context, scheduleId: String, slotEpochSec: Long) {
        val key = slotKey(scheduleId, slotEpochSec)
        val o = snoozes(context).optJSONObject(key) ?: return
        saveSnooze(context, key, o.put("until", 0L))
    }

    /** A fall countdown is on screen when a snooze fires: try again shortly. */
    fun postponeSnooze(context: Context, scheduleId: String, time: String, slotEpochSec: Long) {
        armSnooze(context, slotKey(scheduleId, slotEpochSec), scheduleId, time, slotEpochSec,
            System.currentTimeMillis() + POSTPONE_MS)
    }

    private fun snoozes(context: Context): JSONObject = try {
        JSONObject(FallGuardService.credentialPrefs(context).getString(KEY_SNOOZE, null) ?: "{}")
    } catch (e: Exception) {
        JSONObject()
    }

    /** Writes one entry (null removes it) and drops slots older than the retention. */
    private fun saveSnooze(context: Context, key: String, entry: JSONObject?) {
        val all = snoozes(context)
        if (entry == null) all.remove(key) else all.put(key, entry)
        val cutoff = (System.currentTimeMillis() - HANDLED_RETENTION_MS) / 1000
        for (k in all.keys().asSequence().toList()) {
            if (all.getJSONObject(k).optLong("slot") < cutoff) all.remove(k)
        }
        FallGuardService.credentialPrefs(context).edit().putString(KEY_SNOOZE, all.toString()).apply()
    }

    private fun snoozeIntent(context: Context, key: String, flags: Int, fill: Intent.() -> Unit = {}) =
        PendingIntent.getBroadcast(
            context, SNOOZE_REQUEST_BASE + (key.hashCode() and 0xFFFF),
            Intent(context, MedReminderReceiver::class.java).apply { action = ACTION_FIRE; fill() },
            flags or PendingIntent.FLAG_IMMUTABLE
        )

    private fun armSnooze(
        context: Context,
        key: String,
        scheduleId: String,
        time: String,
        slotEpochSec: Long,
        atMillis: Long,
    ) {
        val pi = snoozeIntent(context, key, PendingIntent.FLAG_UPDATE_CURRENT) {
            putExtra(EXTRA_SCHEDULE_ID, scheduleId)
            putExtra(EXTRA_TIME, time)
            putExtra(EXTRA_SNOOZE_SLOT, slotEpochSec)
        } ?: return
        setAlarm(context, atMillis, pi)
    }

    private fun cancelSnooze(context: Context, key: String) {
        snoozeIntent(context, key, PendingIntent.FLAG_NO_CREATE)?.let {
            context.getSystemService(AlarmManager::class.java).cancel(it)
            it.cancel()
        }
        saveSnooze(context, key, null)
    }

    private fun hhmm(slotEpochSec: Long): String = Instant.ofEpochSecond(slotEpochSec)
        .atZone(ZoneId.systemDefault())
        .toLocalTime()
        .format(DateTimeFormatter.ofPattern("HH:mm"))


    fun load(context: Context): List<MedReminder> = try {
        val raw = FallGuardService.credentialPrefs(context).getString(KEY_LIST, null)
        if (raw == null) emptyList()
        else JSONArray(raw).let { a -> (0 until a.length()).map { MedReminder.fromJson(a.getJSONObject(it)) } }
    } catch (e: Exception) {
        emptyList()
    }

    fun find(context: Context, scheduleId: String) = load(context).firstOrNull { it.scheduleId == scheduleId }

    internal fun requestCodeFor(context: Context, scheduleId: String, time: String): Int? {
        var index = 0
        for (r in load(context)) for (t in r.times) {
            if (nextOccurrenceMillis(t) == null) continue
            if (r.scheduleId == scheduleId && t == time) return REQUEST_BASE + index
            index++
        }
        return null
    }

    /** Re-arms one slot for its next occurrence (after it fired). */
    fun rearmSlot(context: Context, scheduleId: String, time: String) {
        val code = requestCodeFor(context, scheduleId, time) ?: return
        val at = nextOccurrenceMillis(time) ?: return
        arm(context, code, scheduleId, time, at)
    }

    /** Fires the same slot again shortly: a fall countdown was on screen. */
    fun postpone(context: Context, scheduleId: String, time: String) {
        val code = requestCodeFor(context, scheduleId, time) ?: return
        arm(context, code, scheduleId, time, System.currentTimeMillis() + POSTPONE_MS)
    }

    /**
     * When to arm a slot during a re-sync. [next] is "strictly after now", so a
     * sync that runs at the dose time, before the alarm was delivered, would
     * push today's reminder to tomorrow (BT-07). A previously armed instant
     * that has not fired and is only just due (or postponed by at most
     * [POSTPONE_MS]) is therefore kept.
     */
    fun armTime(next: Long, previous: Long, lastFired: Long, now: Long): Long {
        val stillOwed = previous > 0 && previous != lastFired &&
            previous > now - MISSED_GRACE_MS && previous <= now + POSTPONE_MS
        return if (stillOwed) maxOf(previous, now) else next
    }

    /** Remembers that the armed instant of this slot was shown to the HW. */
    fun markFired(context: Context, scheduleId: String, time: String) {
        val prefs = FallGuardService.credentialPrefs(context)
        val armed = prefs.getLong(armedKey(scheduleId, time), 0L)
        prefs.edit().putLong(firedKey(scheduleId, time), armed).apply()
    }

    /**
     * Records that a dose slot was already answered (taken or dismissed) on
     * either native or Flutter, and cancels any active notification for it so
     * neither side shows the same slot a second time.
     */
    fun markHandled(
        context: Context,
        scheduleId: String,
        slotEpochSec: Long,
        nowMs: Long = System.currentTimeMillis(),
    ) {
        val prefs = FallGuardService.credentialPrefs(context)
        val merged = mergeHandledEntries(
            raw = prefs.getString(KEY_HANDLED, null),
            addKey = slotKey(scheduleId, slotEpochSec),
            nowMs = nowMs,
        )
        prefs.edit().putString(KEY_HANDLED, encodeHandledEntries(merged)).apply()
        // An answered slot must not ring again.
        cancelSnooze(context, slotKey(scheduleId, slotEpochSec))
        context.getSystemService(NotificationManager::class.java)
            .cancel(MedReminderReceiver.notificationIdFor(scheduleId, hhmm(slotEpochSec)))
    }

    fun isHandled(
        context: Context,
        scheduleId: String,
        slotEpochSec: Long,
        nowMs: Long = System.currentTimeMillis(),
    ): Boolean {
        val raw = FallGuardService.credentialPrefs(context).getString(KEY_HANDLED, null)
        val pruned = mergeHandledEntries(raw = raw, addKey = null, nowMs = nowMs)
        return pruned.containsKey(slotKey(scheduleId, slotEpochSec))
    }

    fun handledKeys(
        context: Context,
        nowMs: Long = System.currentTimeMillis(),
    ): List<String> {
        val raw = FallGuardService.credentialPrefs(context).getString(KEY_HANDLED, null)
        return mergeHandledEntries(raw = raw, addKey = null, nowMs = nowMs).keys.toList()
    }

    internal fun mergeHandledEntries(
        raw: String?,
        addKey: String?,
        nowMs: Long,
    ): LinkedHashMap<String, Long> {
        val out = LinkedHashMap<String, Long>()
        val cutoff = nowMs - HANDLED_RETENTION_MS
        if (!raw.isNullOrEmpty()) {
            for (line in raw.lineSequence()) {
                val sep = line.lastIndexOf('\t')
                if (sep <= 0) continue
                val key = line.substring(0, sep)
                val ts = line.substring(sep + 1).toLongOrNull() ?: continue
                if (ts >= cutoff) out[key] = ts
            }
        }
        if (!addKey.isNullOrEmpty()) {
            out[addKey] = nowMs
        }
        return out
    }

    internal fun encodeHandledEntries(entries: Map<String, Long>): String =
        entries.entries.joinToString("\n") { "${it.key}\t${it.value}" }

    private fun armedKey(scheduleId: String, time: String) = "med_armed_${scheduleId}_$time"
    private fun firedKey(scheduleId: String, time: String) = "med_fired_${scheduleId}_$time"

    private fun arm(context: Context, requestCode: Int, scheduleId: String, time: String, atMillis: Long) {
        FallGuardService.credentialPrefs(context).edit()
            .putLong(armedKey(scheduleId, time), atMillis).apply()
        val intent = Intent(context, MedReminderReceiver::class.java).apply {
            action = ACTION_FIRE
            putExtra(EXTRA_SCHEDULE_ID, scheduleId)
            putExtra(EXTRA_TIME, time)
        }
        val pi = PendingIntent.getBroadcast(
            context, requestCode, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        setAlarm(context, atMillis, pi)
    }

    private fun setAlarm(context: Context, atMillis: Long, pi: PendingIntent) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()
        if (exact) alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pi)
        else alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMillis, pi)
    }

    /** Next local time matching "HH:MM" strictly after now; null if malformed. */
    fun nextOccurrenceMillis(hhmm: String, now: LocalDateTime = LocalDateTime.now()): Long? {
        val time = slotTime(hhmm) ?: return null
        var next = LocalDateTime.of(now.toLocalDate(), time)
        if (!next.isAfter(now)) next = next.plusDays(1)
        return next.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
    }

    /** Epoch seconds of the slot instant (today at HH:MM, local time). */
    fun slotInstantEpochSec(hhmm: String, today: LocalDate = LocalDate.now()): Long? {
        val time = slotTime(hhmm) ?: return null
        return LocalDateTime.of(today, time).atZone(ZoneId.systemDefault()).toInstant().epochSecond
    }

    /** The slot instant a firing belongs to (today at HH:MM, local time). */
    fun slotInstantIso(hhmm: String, today: LocalDate = LocalDate.now()): String? {
        val sec = slotInstantEpochSec(hhmm, today) ?: return null
        return Instant.ofEpochSecond(sec).toString()
    }

    private fun slotTime(hhmm: String): LocalTime? {
        val p = hhmm.split(":")
        if (p.size != 2) return null
        val h = p[0].toIntOrNull() ?: return null
        val m = p[1].toIntOrNull() ?: return null
        if (h !in 0..23 || m !in 0..59) return null
        return LocalTime.of(h, m)
    }
}

/** Fires one reminder slot; also re-arms everything after a reboot/update. */
class MedReminderReceiver : BroadcastReceiver() {
    companion object {
        const val CHANNEL_ID = "valerion_med_reminder"
        const val CHANNEL_SILENT_ID = "valerion_med_reminder_silent"
        private const val NOTIFICATION_BASE = 3_000

        fun notificationIdFor(scheduleId: String, time: String): Int =
            NOTIFICATION_BASE + (scheduleId + time).hashCode().and(0xFFF)
    }

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> {
                MedReminderScheduler.rearm(context)
                return
            }
            MedReminderScheduler.ACTION_FIRE -> Unit
            else -> return
        }
        val scheduleId = intent.getStringExtra(MedReminderScheduler.EXTRA_SCHEDULE_ID) ?: return
        val time = intent.getStringExtra(MedReminderScheduler.EXTRA_TIME) ?: return
        val reminder = MedReminderScheduler.find(context, scheduleId) ?: return // deleted since

        // A snoozed reminder carries the slot it belongs to (it may be past midnight).
        val snoozedSlot = intent.getLongExtra(MedReminderScheduler.EXTRA_SNOOZE_SLOT, -1L)
        // Never cover a fall countdown / SOS: try again in a minute.
        if (FallGuardService.fallAlertActive) {
            android.util.Log.i("MedReminder", "postponed: fall alert active")
            if (snoozedSlot >= 0) {
                MedReminderScheduler.postponeSnooze(context, scheduleId, time, snoozedSlot)
            } else {
                MedReminderScheduler.postpone(context, scheduleId, time)
            }
            return
        }
        val slotEpochSec: Long
        if (snoozedSlot >= 0) {
            slotEpochSec = snoozedSlot
            MedReminderScheduler.snoozeFired(context, scheduleId, slotEpochSec)
        } else {
            slotEpochSec = MedReminderScheduler.slotInstantEpochSec(time) ?: return
            // Before rearmSlot: that overwrites the armed instant with tomorrow's.
            MedReminderScheduler.markFired(context, scheduleId, time)
            MedReminderScheduler.rearmSlot(context, scheduleId, time)
        }
        val slotIso = Instant.ofEpochSecond(slotEpochSec).toString()
        if (MedReminderScheduler.isHandled(context, scheduleId, slotEpochSec)) {
            android.util.Log.i("MedReminder", "skipped already-handled slot=$time")
            return
        }
        show(context, reminder, time, slotIso, slotEpochSec)
    }

    private fun show(context: Context, r: MedReminder, time: String, slotIso: String, slotEpochSec: Long) {
        val silent = FallGuardService.isAppSilentMode(context)
        ensureChannels(context)
        val notificationId = notificationIdFor(r.scheduleId, time)
        val appInForeground = MainActivity.inForeground && FallGuardService.flutterEngine != null
        if (appInForeground) {
            // App is open: post a normal notification for the chime/shade that
            // points back to MainActivity (never stacking MedReminderActivity),
            // and trigger Flutter's in-app overlay immediately.
            val mainIntent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val mainPi = PendingIntent.getActivity(
                context, notificationId, mainIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val n = NotificationCompat.Builder(context, if (silent) CHANNEL_SILENT_ID else CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setContentTitle("Waktunya minum obat")
                .setContentText("${r.name} — ${r.dose}, ${r.mealLabel}")
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setContentIntent(mainPi)
                .setAutoCancel(true)
                .setSilent(silent)
                .build()
            context.getSystemService(NotificationManager::class.java).notify(notificationId, n)
            FallGuardService.notifyMedReminderFired(r.scheduleId, slotEpochSec, time)
        } else {
            val screen = MedReminderActivity.intent(context, r, time, slotIso, slotEpochSec).apply {
                putExtra(MedReminderActivity.EXTRA_NOTIFICATION_ID, notificationId)
            }
            val pi = PendingIntent.getActivity(
                context, notificationId, screen,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val n = NotificationCompat.Builder(context, if (silent) CHANNEL_SILENT_ID else CHANNEL_ID)
                .setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setContentTitle("Waktunya minum obat")
                .setContentText("${r.name} — ${r.dose}, ${r.mealLabel}")
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setCategory(NotificationCompat.CATEGORY_REMINDER)
                .setFullScreenIntent(pi, true)
                .setContentIntent(pi)
                .setAutoCancel(true)
                .setSilent(silent)
                .build()
            context.getSystemService(NotificationManager::class.java).notify(notificationId, n)
            // Unlocked and in use: the full-screen intent is only a heads-up there.
            if (FallGuardService.canDrawOverlays(context)) {
                try {
                    context.startActivity(screen)
                } catch (e: Exception) {
                    android.util.Log.w("MedReminder", "screen start failed: ${e.javaClass.simpleName}")
                }
            }
        }
        android.util.Log.i("MedReminder", "fired slot=$time silent=$silent " +
            "fsiAllowed=${FallGuardService.canUseFullScreenIntent(context)} " +
            "overlayAllowed=${FallGuardService.canDrawOverlays(context)} appInForeground=$appInForeground")
    }

    private fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java)
        if (nm.getNotificationChannel(CHANNEL_ID) == null) {
            nm.createNotificationChannel(NotificationChannel(
                CHANNEL_ID, "Pengingat Obat", NotificationManager.IMPORTANCE_HIGH
            ).apply { description = "Pengingat jadwal minum obat" })
        }
        if (nm.getNotificationChannel(CHANNEL_SILENT_ID) == null) {
            nm.createNotificationChannel(NotificationChannel(
                CHANNEL_SILENT_ID, "Pengingat Obat (senyap)", NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Pengingat jadwal minum obat"
                setSound(null, null)
            })
        }
    }
}

/** Flutter-free medication API calls. Blocking: worker threads only. */
object MedReminderClient {
    enum class Outcome { OK, AUTH, FAILED, NO_CREDENTIALS }

    private val worker = Executors.newSingleThreadExecutor()

    fun runAsync(task: () -> Unit) = worker.execute(task)

    private fun credentials(context: Context): Pair<String, String>? = try {
        val prefs = FallGuardService.credentialPrefs(context)
        val token = prefs.getString("auth_token", null)
        val baseUrl = prefs.getString("api_base_url", null)
        if (token != null && baseUrl != null) token to baseUrl else null
    } catch (e: Exception) {
        null
    }

    /** POST /medications/{id}/adherence for exactly this slot. */
    fun recordAdherence(context: Context, scheduleId: String, slotIso: String): Outcome {
        val (token, base) = credentials(context) ?: return Outcome.NO_CREDENTIALS
        return when (val code = request(base, token, "POST", "/api/v1/medications/$scheduleId/adherence",
            "{\"scheduled_for\":\"$slotIso\"}").first) {
            in 200..299 -> Outcome.OK
            401, 403 -> Outcome.AUTH
            else -> { android.util.Log.w("MedReminder", "adherence -> HTTP $code"); Outcome.FAILED }
        }
    }

    /** GET /medications (HW scope) -> reminders, or null on any failure. */
    fun fetchSchedules(context: Context): List<MedReminder>? {
        val (token, base) = credentials(context) ?: return null
        val (code, body) = request(base, token, "GET", "/api/v1/medications", null)
        if (code !in 200..299 || body == null) return null
        return try { MedReminder.listFromApi(body) } catch (e: Exception) { null }
    }

    private fun request(base: String, token: String, method: String, path: String, body: String?): Pair<Int, String?> {
        var c: HttpURLConnection? = null
        return try {
            c = (URL("$base$path").openConnection() as HttpURLConnection).apply {
                requestMethod = method
                setRequestProperty("Authorization", "Bearer $token")
                connectTimeout = 10_000
                readTimeout = 10_000
                if (body != null) {
                    setRequestProperty("Content-Type", "application/json")
                    doOutput = true
                }
            }
            if (body != null) OutputStreamWriter(c.outputStream).use { it.write(body); it.flush() }
            val code = c.responseCode
            val text = if (code in 200..299) c.inputStream.bufferedReader().use { it.readText() } else null
            code to text
        } catch (e: Exception) {
            // Path and exception type only: never the token or body.
            android.util.Log.w("MedReminder", "$method $path failed: ${e.javaClass.simpleName}")
            -1 to null
        } finally {
            c?.disconnect()
        }
    }
}
