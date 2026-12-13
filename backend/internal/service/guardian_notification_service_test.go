package service

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

// skipUnlessNotificationTypesWidened gates the S-01 tests on migration 017.
// Before it is applied, `bantuan`/`monitoring_stopped` are rejected by the
// CHECK constraint from migration 006.
func skipUnlessNotificationTypesWidened(t *testing.T, pool *pgxpool.Pool) {
	t.Helper()
	var widened bool
	err := pool.QueryRow(context.Background(), `
		SELECT EXISTS (
			SELECT 1 FROM pg_constraint
			WHERE conrelid = 'guardian_notifications'::regclass
			  AND contype = 'c'
			  AND pg_get_constraintdef(oid) LIKE '%bantuan%'
		)`).Scan(&widened)
	if err != nil || !widened {
		t.Skip("migration 017_notification_types.sql not applied yet on this DB — skipping")
	}
}

func countNotifications(t *testing.T, pool *pgxpool.Pool, guardianUserID, notifType string) int {
	t.Helper()
	var n int
	if err := pool.QueryRow(context.Background(),
		`SELECT COUNT(*) FROM guardian_notifications
		 WHERE guardian_id = $1 AND type = $2`,
		guardianUserID, notifType,
	).Scan(&n); err != nil {
		t.Fatalf("count notifications: %v", err)
	}
	return n
}

// TestGuardianNotificationCreate_WidenedTypes covers the original FR-08 bug:
// the only writer used `bantuan`, which the 006 CHECK rejected while Create
// swallowed the error. After 017 both new types must insert, and an unknown
// type must surface its error instead of returning nil.
func TestGuardianNotificationCreate_WidenedTypes(t *testing.T) {
	pool := testPool(t)
	skipUnlessNotificationTypesWidened(t, pool)
	ctx := context.Background()

	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)
	svc := NewGuardianNotificationService(pool, testEncryptionKey)

	if err := svc.Create(ctx, hwProfileID, model.NotificationBantuan,
		"Permintaan Bantuan", "Heart Warrior Anda meminta untuk dihubungi."); err != nil {
		t.Fatalf("Create(bantuan): %v", err)
	}
	if err := svc.Create(ctx, hwProfileID, model.NotificationMonitoringStopped,
		"Pemantauan berhenti", "FallGuard tidak berjalan."); err != nil {
		t.Fatalf("Create(monitoring_stopped): %v", err)
	}
	if n := countNotifications(t, pool, guardianUserID, model.NotificationBantuan); n != 1 {
		t.Errorf("bantuan rows = %d, want 1", n)
	}
	if n := countNotifications(t, pool, guardianUserID, model.NotificationMonitoringStopped); n != 1 {
		t.Errorf("monitoring_stopped rows = %d, want 1", n)
	}

	// A type outside the closed set must be an error now, not a silent no-op.
	if err := svc.Create(ctx, hwProfileID, "not_a_type", "t", "d"); err == nil {
		t.Fatal("Create(unknown type): expected an error, got nil")
	}
}

// TestGuardianNotificationCreate_NoGuardianIsNoop: a HW that is not paired yet
// has nobody to notify — nil, no row, no error.
func TestGuardianNotificationCreate_NoGuardianIsNoop(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()

	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)
	if _, err := pool.Exec(ctx,
		`UPDATE heart_warrior_profiles SET guardian_id = NULL WHERE id = $1`, hwProfileID,
	); err != nil {
		t.Fatalf("unlink HW: %v", err)
	}

	svc := NewGuardianNotificationService(pool, testEncryptionKey)
	if err := svc.Create(ctx, hwProfileID, model.NotificationSOS, "SOS", "detail"); err != nil {
		t.Fatalf("Create without guardian: %v", err)
	}
	if n := countNotifications(t, pool, guardianUserID, model.NotificationSOS); n != 0 {
		t.Errorf("rows = %d, want 0", n)
	}
}

// TestMaybeNotifyLowBattery_DedupesWithinWindow covers FR-08 low battery: the
// HW PATCHes its location every 1-5 minutes, so one warning per 6 hours is
// enforced in SQL, and levels above the threshold write nothing.
func TestMaybeNotifyLowBattery_DedupesWithinWindow(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()

	guardianUserID, hwUserID, _ := seedGuardianAndHW(t, pool)
	svc := NewGuardianNotificationService(pool, testEncryptionKey)

	if err := svc.MaybeNotifyLowBattery(ctx, hwUserID, 10); err != nil {
		t.Fatalf("first low battery: %v", err)
	}
	if err := svc.MaybeNotifyLowBattery(ctx, hwUserID, 8); err != nil {
		t.Fatalf("second low battery: %v", err)
	}
	if err := svc.MaybeNotifyLowBattery(ctx, hwUserID, 16); err != nil {
		t.Fatalf("battery above threshold: %v", err)
	}

	if n := countNotifications(t, pool, guardianUserID, model.NotificationLowBattery); n != 1 {
		t.Fatalf("low_battery rows = %d, want 1 (6h dedupe)", n)
	}

	var title, detail string
	if err := pool.QueryRow(ctx,
		`SELECT title, detail FROM guardian_notifications
		 WHERE guardian_id = $1 AND type = $2`,
		guardianUserID, model.NotificationLowBattery,
	).Scan(&title, &detail); err != nil {
		t.Fatalf("read low battery row: %v", err)
	}
	if !strings.Contains(detail, "10%") {
		t.Errorf("detail = %q, want the first reported level (10%%)", detail)
	}
	if title == "" {
		t.Error("title is empty")
	}
}

// TestGetForGuardian_DerivedMissedDoses: FR-08's "dosis terlewat" category is
// derived on read (D3), never stored, and must not raise the badge. Also
// checks that only the caller's own linked HW is considered.
func TestGetForGuardian_DerivedMissedDoses(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	ctx := context.Background()

	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)
	otherGuardianID, _, _ := seedGuardianAndHW(t, pool)

	// One unread stored event: the badge must be exactly 1, independent of the
	// derived list below it.
	svc := NewGuardianNotificationService(pool, testEncryptionKey)
	if _, err := pool.Exec(ctx,
		`INSERT INTO guardian_notifications (guardian_id, hw_id, type, title, detail)
		 VALUES ($1, $2, 'sos', 'SOS Darurat', 'Bantuan segera.')`,
		guardianUserID, hwProfileID,
	); err != nil {
		t.Fatalf("seed stored notification: %v", err)
	}

	// A slot yesterday at the current wall-clock minute: always past
	// missedGrace, always inside the 7-day window, whatever time the test runs.
	slot := time.Now().AddDate(0, 0, -1).Truncate(time.Minute)
	if _, err := pool.Exec(ctx, `
		INSERT INTO medication_schedules (heart_warrior_id, medication_name, dose, times, created_at)
		VALUES ($1, pgp_sym_encrypt('Bisoprolol', $2), pgp_sym_encrypt('5mg', $2), $3, NOW() - INTERVAL '3 days')`,
		hwProfileID, testEncryptionKey, []string{slot.Format("15:04")},
	); err != nil {
		t.Fatalf("seed schedule: %v", err)
	}

	feed, err := svc.GetForGuardian(ctx, guardianUserID)
	if err != nil {
		t.Fatalf("GetForGuardian: %v", err)
	}
	if len(feed.Data) != 1 {
		t.Fatalf("data rows = %d, want 1", len(feed.Data))
	}
	if feed.UnreadCount != 1 {
		t.Errorf("unread_count = %d, want 1 (derived items must not count)", feed.UnreadCount)
	}
	if len(feed.Derived) == 0 {
		t.Fatal("expected derived missed doses, got none")
	}
	for _, d := range feed.Derived {
		if d.HeartWarriorID != hwProfileID {
			t.Errorf("derived item for hw %q, want %q", d.HeartWarriorID, hwProfileID)
		}
		if d.MedicationName != "Bisoprolol" {
			t.Errorf("derived medication = %q, want Bisoprolol", d.MedicationName)
		}
		if d.SlotAt.After(time.Now()) {
			t.Errorf("derived slot is in the future: %s", d.SlotAt)
		}
	}

	// Another Guardian must not see this HW's derived doses.
	otherFeed, err := svc.GetForGuardian(ctx, otherGuardianID)
	if err != nil {
		t.Fatalf("GetForGuardian(other): %v", err)
	}
	if len(otherFeed.Derived) != 0 {
		t.Errorf("other Guardian derived = %d, want 0", len(otherFeed.Derived))
	}
}

// Phase C regression: a Guardian with 2 linked Heart Warriors must see the
// exact hw_id and hw_name on both stored notifications and derived missed
// doses, with zero cross-guardian leakage.
func TestGetForGuardian_IncludesHWIDAndNameForMultipleHWs(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	ctx := context.Background()

	guardianID, _, hw1ID := seedGuardianAndHW(t, pool)
	otherGuardianID, _, hw2ID := seedGuardianAndHW(t, pool)

	// Reassign hw2 to the same guardian with a distinct name.
	if _, err := pool.Exec(ctx,
		`UPDATE heart_warrior_profiles SET full_name = 'Budi Santoso' WHERE id = $1`, hw1ID,
	); err != nil {
		t.Fatalf("rename hw1: %v", err)
	}
	if _, err := pool.Exec(ctx,
		`UPDATE heart_warrior_profiles SET guardian_id = $1, full_name = 'Siti Rahma' WHERE id = $2`,
		guardianID, hw2ID,
	); err != nil {
		t.Fatalf("link hw2: %v", err)
	}

	svc := NewGuardianNotificationService(pool, testEncryptionKey)
	if err := svc.Create(ctx, hw1ID, model.NotificationYellowAlert, "Yellow Alert", "Pusing"); err != nil {
		t.Fatalf("create notif hw1: %v", err)
	}
	if err := svc.Create(ctx, hw2ID, model.NotificationYellowAlert, "Yellow Alert", "Sesak"); err != nil {
		t.Fatalf("create notif hw2: %v", err)
	}

	feed, err := svc.GetForGuardian(ctx, guardianID)
	if err != nil {
		t.Fatalf("GetForGuardian: %v", err)
	}
	gotNames := map[string]string{}
	for _, n := range feed.Data {
		gotNames[n.HWID] = n.HWName
	}
	if gotNames[hw1ID] != "Budi Santoso" {
		t.Errorf("hw1 name = %q, want Budi Santoso", gotNames[hw1ID])
	}
	if gotNames[hw2ID] != "Siti Rahma" {
		t.Errorf("hw2 name = %q, want Siti Rahma", gotNames[hw2ID])
	}

	otherFeed, err := svc.GetForGuardian(ctx, otherGuardianID)
	if err != nil {
		t.Fatalf("GetForGuardian(other): %v", err)
	}
	if len(otherFeed.Data) != 0 {
		t.Errorf("other guardian saw %d rows, want 0", len(otherFeed.Data))
	}
}
