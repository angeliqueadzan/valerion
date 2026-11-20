package service

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

func seedEncryptedSchedule(t *testing.T, pool *pgxpool.Pool, hwProfileID, name, dose string, times []string, createdAt time.Time) string {
	t.Helper()
	var id string
	if err := pool.QueryRow(context.Background(), `
		INSERT INTO medication_schedules (heart_warrior_id, medication_name, dose, times, created_at)
		VALUES ($1, pgp_sym_encrypt($2, $4), pgp_sym_encrypt($3, $4), $5, $6)
		RETURNING id`,
		hwProfileID, name, dose, testEncryptionKey, times, createdAt,
	).Scan(&id); err != nil {
		t.Fatalf("seed schedule: %v", err)
	}
	return id
}

func slotStatuses(slots []model.TodayDose) map[string]string {
	out := make(map[string]string, len(slots))
	for _, s := range slots {
		out[s.SlotAt.Format("15:04")] = s.Status
	}
	return out
}

// TestGetTodayStatus_DerivesMissedAndPending covers FR-21: at 10:30 the 08:00
// slot is past the 2-hour grace window with no confirmation (missed), while
// 20:00 is still pending. Nothing may be written for "missed" (D3).
func TestGetTodayStatus_DerivesMissedAndPending(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	ctx := context.Background()

	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)
	now := time.Date(2026, 11, 16, 10, 30, 0, 0, time.Local)
	scheduleID := seedEncryptedSchedule(t, pool, hwProfileID, "Bisoprolol", "5 mg",
		[]string{"08:00", "20:00"}, now.AddDate(0, 0, -3))

	svc := NewMedicationService(pool, testEncryptionKey)
	st, err := svc.getTodayStatus(ctx, guardianUserID, model.RoleGuardian, hwProfileID, now)
	if err != nil {
		t.Fatalf("getTodayStatus: %v", err)
	}

	if st.Date != "2026-11-16" {
		t.Errorf("date = %q, want 2026-11-16", st.Date)
	}
	if len(st.Slots) != 2 {
		t.Fatalf("slots = %d, want 2: %+v", len(st.Slots), st.Slots)
	}
	want := map[string]string{"08:00": model.AdherenceMissed, "20:00": AdherencePending}
	if got := slotStatuses(st.Slots); got["08:00"] != want["08:00"] || got["20:00"] != want["20:00"] {
		t.Errorf("statuses = %+v, want %+v", got, want)
	}
	if st.Summary["missed"] != 1 || st.Summary["pending"] != 1 || st.Summary["taken"] != 0 || st.Summary["total"] != 2 {
		t.Errorf("summary = %+v", st.Summary)
	}
	if st.Slots[0].MedicationName != "Bisoprolol" || st.Slots[0].Dose != "5 mg" {
		t.Errorf("slot[0] = %+v, want name/dose decrypted", st.Slots[0])
	}
	// The 08:00 slot has no confirmation: "missed" must stay derived, not stored.
	var stored int
	if err := pool.QueryRow(ctx,
		`SELECT COUNT(*) FROM medication_adherence_records WHERE medication_schedule_id = $1`,
		scheduleID,
	).Scan(&stored); err != nil {
		t.Fatalf("count records: %v", err)
	}
	if stored != 0 {
		t.Errorf("adherence records = %d, want 0 (D3: nothing written for missed)", stored)
	}
}

// TestGetTodayStatus_TakenCountsOnTimeAndLate: summary.taken counts on_time AND
// late (both are confirmed doses), while summary.late stays a separate detail.
func TestGetTodayStatus_TakenCountsOnTimeAndLate(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	ctx := context.Background()

	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)
	now := time.Date(2026, 11, 16, 10, 30, 0, 0, time.Local)
	scheduleID := seedEncryptedSchedule(t, pool, hwProfileID, "Aspirin", "100 mg",
		[]string{"08:00", "09:00"}, now.AddDate(0, 0, -3))

	for _, rec := range []struct {
		at     time.Time
		status string
	}{
		{time.Date(2026, 11, 16, 8, 0, 0, 0, time.Local), model.AdherenceOnTime},
		{time.Date(2026, 11, 16, 9, 0, 0, 0, time.Local), model.AdherenceLate},
	} {
		if _, err := pool.Exec(ctx,
			`INSERT INTO medication_adherence_records (medication_schedule_id, status, scheduled_for)
			 VALUES ($1, $2, $3)`,
			scheduleID, rec.status, rec.at,
		); err != nil {
			t.Fatalf("seed adherence record: %v", err)
		}
	}

	st, err := NewMedicationService(pool, testEncryptionKey).
		getTodayStatus(ctx, guardianUserID, model.RoleGuardian, hwProfileID, now)
	if err != nil {
		t.Fatalf("getTodayStatus: %v", err)
	}
	if st.Summary["taken"] != 2 || st.Summary["late"] != 1 ||
		st.Summary["missed"] != 0 || st.Summary["pending"] != 0 {
		t.Fatalf("summary = %+v, want taken=2 late=1 missed=0 pending=0", st.Summary)
	}
	if got := slotStatuses(st.Slots); got["08:00"] != model.AdherenceOnTime || got["09:00"] != model.AdherenceLate {
		t.Errorf("statuses = %+v", got)
	}
}

// TestGetTodayStatus_Scoping: a Guardian must name the HW and may only read a
// linked one; a HW role reads its own profile (D1 lesson).
func TestGetTodayStatus_Scoping(t *testing.T) {
	pool := testPool(t)
	skipUnlessHealthColumnsEncrypted(t, pool)
	ctx := context.Background()

	guardianUserID, hwUserID, hwProfileID := seedGuardianAndHW(t, pool)
	otherGuardianID, _, _ := seedGuardianAndHW(t, pool)
	now := time.Date(2026, 11, 16, 10, 30, 0, 0, time.Local)

	svc := NewMedicationService(pool, testEncryptionKey)

	if _, err := svc.getTodayStatus(ctx, guardianUserID, model.RoleGuardian, "", now); err == nil {
		t.Fatal("Guardian without heart_warrior_id: expected an error")
	}
	if _, err := svc.getTodayStatus(ctx, otherGuardianID, model.RoleGuardian, hwProfileID, now); !errors.Is(err, ErrNotLinkedToGuardian) {
		t.Fatalf("unlinked Guardian: expected ErrNotLinkedToGuardian, got %v", err)
	}
	if _, err := svc.getTodayStatus(ctx, hwUserID, model.RoleHeartWarrior, "", now); err != nil {
		t.Fatalf("HW reading own status: %v", err)
	}
}
