package service

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

// TestGetActivityLog_DecryptsMedicationName is the regression test for the
// post-migration-014 read bug: medication_name is pgcrypto-encrypted bytea,
// and the activity log used to SELECT it raw, so the Guardian's Aktivitas
// tab failed (or showed ciphertext) as soon as one dose was confirmed.
// Gated on migration 014, same as the other encryption tests.
func TestGetActivityLog_DecryptsMedicationName(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()

	var dataType string
	err := pool.QueryRow(ctx,
		`SELECT data_type FROM information_schema.columns
		 WHERE table_name = 'medication_schedules' AND column_name = 'medication_name'`,
	).Scan(&dataType)
	if err != nil || dataType != "bytea" {
		t.Skip("migration 014_encrypt_health_columns.sql not applied yet on this DB â€” skipping")
	}

	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)
	scheduleID := seedSchedule(t, pool, hwProfileID) // medication_name = "Aspirin"
	if _, err := pool.Exec(ctx,
		`INSERT INTO medication_adherence_records (medication_schedule_id, status, scheduled_for)
		 VALUES ($1, 'on_time', NOW())`, scheduleID,
	); err != nil {
		t.Fatalf("seed adherence record: %v", err)
	}

	svc := NewGuardianActivityService(pool, testEncryptionKey)
	items, err := svc.GetActivityLog(ctx, guardianUserID, hwProfileID, "week")
	if err != nil {
		t.Fatalf("GetActivityLog: %v", err)
	}
	if len(items) != 1 {
		t.Fatalf("expected 1 activity item, got %d: %+v", len(items), items)
	}
	if want := "Aspirin diminum"; items[0].Title != want {
		t.Fatalf("title = %q, want %q", items[0].Title, want)
	}
}

// skipUnlessHealthColumnsEncrypted gates the DB-backed tests below on
// migration 014, like the other encryption-dependent tests in this package.
func skipUnlessHealthColumnsEncrypted(t *testing.T, pool *pgxpool.Pool) {
	t.Helper()
	var dataType string
	err := pool.QueryRow(context.Background(),
		`SELECT data_type FROM information_schema.columns
		 WHERE table_name = 'medication_schedules' AND column_name = 'medication_name'`,
	).Scan(&dataType)
	if err != nil || dataType != "bytea" {
		t.Skip("migration 014_encrypt_health_columns.sql not applied yet on this DB â€” skipping")
	}
}

func activityItemsOfType(items []model.ActivityItem, typ string) []model.ActivityItem {
	var out []model.ActivityItem
	for _, it := range items {
		if it.Type == typ {
			out = append(out, it)
		}
	}
	return out
}

// TestGetActivityLog_IncludesFallCancellation covers FR-05/FR-22 (K-03): a
// dismissed fall detection must appear in the linked Guardian's timeline as
// exactly one informational item, and must stay invisible to a Guardian who
// is not linked to that Heart Warrior.
func TestGetActivityLog_IncludesFallCancellation(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	ctx := context.Background()

	guardianA, _, hwAProfileID := seedGuardianAndHW(t, pool)
	guardianB, _, _ := seedGuardianAndHW(t, pool)
	if _, err := pool.Exec(ctx,
		`INSERT INTO fall_cancellations (heart_warrior_id, detected_at) VALUES ($1, NOW() - INTERVAL '20 seconds')`,
		hwAProfileID,
	); err != nil {
		t.Fatalf("seed fall cancellation: %v", err)
	}

	svc := NewGuardianActivityService(pool, testEncryptionKey)

	items, err := svc.GetActivityLog(ctx, guardianA, hwAProfileID, "week")
	if err != nil {
		t.Fatalf("GetActivityLog: %v", err)
	}
	cancelled := activityItemsOfType(items, "fall_cancelled")
	if len(cancelled) != 1 {
		t.Fatalf("expected exactly 1 fall_cancelled item, got %d: %+v", len(cancelled), items)
	}
	if cancelled[0].Title != "Deteksi jatuh dibatalkan" {
		t.Errorf("title = %q", cancelled[0].Title)
	}
	// A dismissed detection must not masquerade as a confirmed fall / SOS.
	if n := len(activityItemsOfType(items, "fall_detected")) + len(activityItemsOfType(items, "sos")); n != 0 {
		t.Errorf("dismissed detection produced %d SOS/fall items", n)
	}

	if _, err := svc.GetActivityLog(ctx, guardianB, hwAProfileID, "week"); !errors.Is(err, ErrNotLinkedToGuardian) {
		t.Fatalf("unrelated Guardian: expected ErrNotLinkedToGuardian, got %v", err)
	}
}

// TestMissedDose_TimelineAndReportAgree covers K-02 end to end against the
// real schema: a slot with no confirmation, older than the grace window,
// shows up as "terlewat" in the Guardian timeline AND as "missed" in the
// clinical report â€” both views go through DeriveDoseStatuses.
func TestMissedDose_TimelineAndReportAgree(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	ctx := context.Background()

	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)

	// One slot yesterday at the current wall-clock minute: always older than
	// missedGrace, always inside the "week" window, whatever time the test
	// runs. created_at is backdated so the slot is after schedule creation.
	slot := time.Now().AddDate(0, 0, -1).Truncate(time.Minute)
	if _, err := pool.Exec(ctx, `
		INSERT INTO medication_schedules (heart_warrior_id, medication_name, dose, times, created_at)
		VALUES ($1, pgp_sym_encrypt('Bisoprolol', $2), pgp_sym_encrypt('5mg', $2), $3, NOW() - INTERVAL '3 days')`,
		hwProfileID, testEncryptionKey, []string{slot.Format("15:04")},
	); err != nil {
		t.Fatalf("seed schedule: %v", err)
	}

	items, err := NewGuardianActivityService(pool, testEncryptionKey).
		GetActivityLog(ctx, guardianUserID, hwProfileID, "week")
	if err != nil {
		t.Fatalf("GetActivityLog: %v", err)
	}
	missed := activityItemsOfType(items, "missed_dose")
	if len(missed) == 0 {
		t.Fatalf("expected missed_dose items in the timeline, got none: %+v", items)
	}
	for _, m := range missed {
		if m.Title != "Bisoprolol terlewat" {
			t.Errorf("missed item title = %q", m.Title)
		}
		if m.Timestamp.After(time.Now()) {
			t.Errorf("missed item is timestamped in the future: %s", m.Timestamp)
		}
	}

	report, err := NewMedicationService(pool, testEncryptionKey).
		GetReport(ctx, guardianUserID, model.RoleGuardian, hwProfileID, "week")
	if err != nil {
		t.Fatalf("GetReport: %v", err)
	}
	day := slot.Format("2006-01-02")
	if got := report.Rows[day]["Bisoprolol"]; got != model.AdherenceMissed {
		t.Fatalf("report[%s][Bisoprolol] = %q, want %q (rows: %+v)", day, got, model.AdherenceMissed, report.Rows)
	}
}

func TestFillAdherenceReportRows_WorstStatusWins(t *testing.T) {
	day := time.Date(2026, 11, 14, 0, 0, 0, 0, time.Local)
	dose := func(name, status string, hour int) DerivedDose {
		return DerivedDose{MedicationName: name, Status: status, SlotAt: day.Add(time.Duration(hour) * time.Hour)}
	}
	cases := []struct {
		name  string
		doses []DerivedDose
		want  string
	}{
		{"missed morning is not hidden by on-time evening", []DerivedDose{
			dose("A", model.AdherenceMissed, 8), dose("A", model.AdherenceOnTime, 20)}, model.AdherenceMissed},
		{"order of doses does not matter", []DerivedDose{
			dose("A", model.AdherenceOnTime, 8), dose("A", model.AdherenceMissed, 20)}, model.AdherenceMissed},
		{"late beats pending and on_time", []DerivedDose{
			dose("A", model.AdherenceOnTime, 8), dose("A", model.AdherenceLate, 13), dose("A", AdherencePending, 20)}, model.AdherenceLate},
		{"day still in progress reads pending, not on_time", []DerivedDose{
			dose("A", model.AdherenceOnTime, 8), dose("A", AdherencePending, 20)}, AdherencePending},
		{"all on time", []DerivedDose{
			dose("A", model.AdherenceOnTime, 8), dose("A", model.AdherenceOnTime, 20)}, model.AdherenceOnTime},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			report := &model.AdherenceReport{Rows: map[string]map[string]string{}}
			fillAdherenceReportRows(report, tc.doses)
			if got := report.Rows["2026-11-14"]["A"]; got != tc.want {
				t.Fatalf("got %q, want %q", got, tc.want)
			}
		})
	}
}

// monitoringStoppedAllowed reports whether migration 017 is applied, i.e.
// whether the CHECK on guardian_notifications.type accepts 'monitoring_stopped'.
func monitoringStoppedAllowed(t *testing.T, pool *pgxpool.Pool) bool {
	t.Helper()
	var def string
	err := pool.QueryRow(context.Background(), `
		SELECT COALESCE(string_agg(pg_get_constraintdef(oid), ' '), '')
		FROM pg_constraint
		WHERE conrelid = 'guardian_notifications'::regclass AND contype = 'c'`).Scan(&def)
	if err != nil {
		t.Fatalf("read guardian_notifications constraints: %v", err)
	}
	return strings.Contains(def, "monitoring_stopped")
}

func countMonitoringStopped(t *testing.T, pool *pgxpool.Pool, hwProfileID string) int {
	t.Helper()
	var n int
	if err := pool.QueryRow(context.Background(),
		`SELECT COUNT(*) FROM guardian_notifications WHERE hw_id = $1 AND type = 'monitoring_stopped'`,
		hwProfileID).Scan(&n); err != nil {
		t.Fatalf("count: %v", err)
	}
	return n
}

// K-01 Â§4: a Heart Warrior with no Guardian is not an error and writes nothing.
func TestReportMonitoringStopped_NoGuardian(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	ctx := context.Background()

	_, hwUserID, hwProfileID := seedGuardianAndHW(t, pool)
	if _, err := pool.Exec(ctx,
		`UPDATE heart_warrior_profiles SET guardian_id = NULL WHERE id = $1`, hwProfileID); err != nil {
		t.Fatalf("unlink: %v", err)
	}

	svc := NewEmergencyService(pool, NewNotificationService(pool, nil), nil, nil)
	res, err := svc.ReportMonitoringStopped(ctx, hwUserID)
	if err != nil {
		t.Fatalf("ReportMonitoringStopped: %v", err)
	}
	if res.Notified || res.Reason != "no_guardian" {
		t.Fatalf("result = %+v, want not notified / no_guardian", res)
	}
	if n := countMonitoringStopped(t, pool, hwProfileID); n != 0 {
		t.Fatalf("%d inbox row(s) written for a HW without a Guardian", n)
	}
}

// Before migration 017 the CHECK constraint rejects the inbox row. The push
// channel must still fire: the result is Notified even though no row exists.
func TestReportMonitoringStopped_PushSurvivesInboxFailure(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	if monitoringStoppedAllowed(t, pool) {
		t.Skip("migration 017 is applied on this DB â€” the inbox insert cannot fail here")
	}
	_, hwUserID, hwProfileID := seedGuardianAndHW(t, pool)

	svc := NewEmergencyService(pool, NewNotificationService(pool, nil), nil, nil)
	res, err := svc.ReportMonitoringStopped(context.Background(), hwUserID)
	if err != nil {
		t.Fatalf("ReportMonitoringStopped: %v", err)
	}
	if !res.Notified {
		t.Fatalf("result = %+v, want Notified even though the inbox insert was rejected", res)
	}
	if n := countMonitoringStopped(t, pool, hwProfileID); n != 0 {
		t.Fatalf("expected no inbox row before migration 017, found %d", n)
	}
}

// K-01 Â§4: two reports in a row -> one inbox row, one alert. Needs
// migration 017 (the dedupe is keyed on the inbox row).
func TestReportMonitoringStopped_IdempotentWithinWindow(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	if !monitoringStoppedAllowed(t, pool) {
		t.Skip("migration 017_notification_types.sql not applied yet on this DB â€” skipping")
	}
	ctx := context.Background()
	_, hwUserID, hwProfileID := seedGuardianAndHW(t, pool)
	svc := NewEmergencyService(pool, NewNotificationService(pool, nil), nil, nil)

	first, err := svc.ReportMonitoringStopped(ctx, hwUserID)
	if err != nil || !first.Notified {
		t.Fatalf("first report: res=%+v err=%v", first, err)
	}
	second, err := svc.ReportMonitoringStopped(ctx, hwUserID)
	if err != nil || second.Notified || second.Reason != "duplicate" {
		t.Fatalf("second report: res=%+v err=%v, want duplicate", second, err)
	}
	if n := countMonitoringStopped(t, pool, hwProfileID); n != 1 {
		t.Fatalf("%d inbox rows after two reports, want 1", n)
	}

	// A stop outside the window is a new event and must alert again.
	if _, err := pool.Exec(ctx, `
		UPDATE guardian_notifications SET created_at = NOW() - INTERVAL '6 minutes'
		WHERE hw_id = $1 AND type = 'monitoring_stopped'`, hwProfileID); err != nil {
		t.Fatalf("age row: %v", err)
	}
	third, err := svc.ReportMonitoringStopped(ctx, hwUserID)
	if err != nil || !third.Notified {
		t.Fatalf("report after the window: res=%+v err=%v", third, err)
	}
}

// Phase G: when the server runs in UTC and local time is 02:00 WIB (19:00 UTC
// previous day), "today" must start at 00:00 WIB (17:00 UTC previous day), so
// events between 00:00 and 07:00 WIB are never excluded.
func TestPeriodSinceAt_WIBEarlyMorning(t *testing.T) {
	// 2026-12-13 02:00 WIB == 2026-12-12 19:00 UTC
	nowUTC := time.Date(2026, 12, 12, 19, 0, 0, 0, time.UTC)
	got := periodSinceAt("today", nowUTC)
	want := time.Date(2026, 12, 13, 0, 0, 0, 0, wibLocation)
	if !got.Equal(want) {
		t.Fatalf("periodSinceAt(today, 02:00 WIB in UTC) = %s, want %s", got, want)
	}
	// An event at 00:30 WIB (17:30 UTC) must be >= cutoff.
	eventAt0030WIB := time.Date(2026, 12, 12, 17, 30, 0, 0, time.UTC)
	if eventAt0030WIB.Before(got) {
		t.Fatalf("event at 00:30 WIB (%s) fell before cutoff (%s)", eventAt0030WIB, got)
	}
}

// Phase D, E, F: yellow_alert_logs returns latitude/longitude; emergency_alerts
// returns status and battery_level without embedding raw coordinates in Detail.
func TestGetActivityLog_YellowAlertLocationAndAlertMetadata(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	ctx := context.Background()

	guardianID, _, hwID := seedGuardianAndHW(t, pool)
	if _, err := pool.Exec(ctx,
		`INSERT INTO yellow_alert_logs (heart_warrior_id, symptoms, trigger_source, latitude, longitude)
		 VALUES ($1, 'Pusing dan lemas', 'button', -6.9730, 107.6303)`, hwID,
	); err != nil {
		t.Fatalf("seed yellow alert: %v", err)
	}
	if _, err := pool.Exec(ctx,
		`INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, latitude, longitude, status, battery_level)
		 VALUES ($1, 'fall_detected', 'red', -6.9731, 107.6304, 'active', 64)`, hwID,
	); err != nil {
		t.Fatalf("seed fall alert: %v", err)
	}

	items, err := NewGuardianActivityService(pool, testEncryptionKey).GetActivityLog(ctx, guardianID, hwID, "today")
	if err != nil {
		t.Fatalf("GetActivityLog: %v", err)
	}

	yellows := activityItemsOfType(items, "yellow_alert")
	if len(yellows) != 1 {
		t.Fatalf("yellow items = %d, want 1", len(yellows))
	}
	if yellows[0].Latitude == nil || yellows[0].Longitude == nil {
		t.Fatalf("yellow alert missing lat/lng: %+v", yellows[0])
	}

	falls := activityItemsOfType(items, "fall_detected")
	if len(falls) != 1 {
		t.Fatalf("fall items = %d, want 1", len(falls))
	}
	if falls[0].Status != "active" {
		t.Errorf("fall status = %q, want active", falls[0].Status)
	}
	if falls[0].BatteryLevel == nil || *falls[0].BatteryLevel != 64 {
		t.Errorf("fall battery = %v, want 64", falls[0].BatteryLevel)
	}
	if strings.Contains(falls[0].Detail, "-6.97") {
		t.Errorf("fall detail should not contain raw coordinates: %q", falls[0].Detail)
	}
}
