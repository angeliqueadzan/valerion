package service

import (
	"context"
	"errors"
	"fmt"
	"math/rand"
	"os"
	"sync/atomic"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/joho/godotenv"

	"github.com/angelique/valerion-backend/internal/model"
)

// phone_number is VARCHAR(20); testPhoneSeq + rand keeps fixtures short and
// unique across the two seedGuardianAndHW calls in the same test run.
var testPhoneSeq atomic.Int32

func testPhone(role byte) string {
	n := testPhoneSeq.Add(1)
	return fmt.Sprintf("+62%c%d%04d", role, n, rand.Intn(10000))
}

// testPool opens a real Postgres connection for this integration test,
// skipping gracefully when DATABASE_URL isn't configured (CI / another dev's
// machine) rather than failing the whole suite. AGENTS.md <database>: tests
// never run migrations — this assumes the schema already exists, same as the
// running backend would.
func testPool(t *testing.T) *pgxpool.Pool {
	t.Helper()
	_ = godotenv.Load("../../.env")
	dsn := os.Getenv("DATABASE_URL")
	if dsn == "" {
		t.Skip("DATABASE_URL not set — skipping integration test")
	}
	pool, err := pgxpool.New(context.Background(), dsn)
	if err != nil {
		t.Fatalf("connect: %v", err)
	}
	t.Cleanup(pool.Close)
	return pool
}

// seedGuardianAndHW inserts one guardian + one linked HW, each with a unique
// throwaway phone number. Deleting the two `users` rows in t.Cleanup cascades
// to heart_warrior_profiles and medication_schedules (ON DELETE CASCADE), so
// no separate cleanup is needed per child row.
func seedGuardianAndHW(t *testing.T, pool *pgxpool.Pool) (guardianUserID, hwUserID, hwProfileID string) {
	t.Helper()
	ctx := context.Background()

	err := pool.QueryRow(ctx,
		`INSERT INTO users (phone_number, role) VALUES ($1, 'guardian') RETURNING id`,
		testPhone('g'),
	).Scan(&guardianUserID)
	if err != nil {
		t.Fatalf("seed guardian user: %v", err)
	}
	t.Cleanup(func() {
		pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1`, guardianUserID)
	})

	err = pool.QueryRow(ctx,
		`INSERT INTO users (phone_number, role) VALUES ($1, 'heart_warrior') RETURNING id`,
		testPhone('h'),
	).Scan(&hwUserID)
	if err != nil {
		t.Fatalf("seed hw user: %v", err)
	}
	t.Cleanup(func() {
		pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1`, hwUserID)
	})

	// comorbidities/allergies lost their DEFAULT '{}' in migration 014 (a
	// text[] default can't auto-cast to the new bytea type — see that
	// migration's comment) — insert explicitly once it's applied, same
	// live-schema check as seedSchedule below, so this helper keeps working
	// on both sides of that migration.
	var dataType string
	_ = pool.QueryRow(ctx,
		`SELECT data_type FROM information_schema.columns
		 WHERE table_name = 'heart_warrior_profiles' AND column_name = 'comorbidities'`,
	).Scan(&dataType)

	if dataType == "bytea" {
		err = pool.QueryRow(ctx,
			`INSERT INTO heart_warrior_profiles (user_id, full_name, guardian_id, paired_at, comorbidities, allergies)
			 VALUES ($1, 'Test HW', $2, NOW(), pgp_sym_encrypt('[]', $3), pgp_sym_encrypt('[]', $3))
			 RETURNING id`,
			hwUserID, guardianUserID, testEncryptionKey,
		).Scan(&hwProfileID)
	} else {
		err = pool.QueryRow(ctx,
			`INSERT INTO heart_warrior_profiles (user_id, full_name, guardian_id, paired_at)
			 VALUES ($1, 'Test HW', $2, NOW()) RETURNING id`,
			hwUserID, guardianUserID,
		).Scan(&hwProfileID)
	}
	if err != nil {
		t.Fatalf("seed hw profile: %v", err)
	}
	return guardianUserID, hwUserID, hwProfileID
}

// medication_name/dose become pgcrypto-encrypted bytea columns once
// migration 014 (NFR-05) is applied — this stays correct on both sides of
// that migration by checking the live column type, rather than assuming
// one or the other (this test predates 014 and must not break the moment
// it ships, same reasoning as the data_type gate in profile_service_test.go).
func seedSchedule(t *testing.T, pool *pgxpool.Pool, hwProfileID string) string {
	t.Helper()
	ctx := context.Background()

	var dataType string
	_ = pool.QueryRow(ctx,
		`SELECT data_type FROM information_schema.columns
		 WHERE table_name = 'medication_schedules' AND column_name = 'medication_name'`,
	).Scan(&dataType)

	var id string
	var err error
	if dataType == "bytea" {
		err = pool.QueryRow(ctx,
			`INSERT INTO medication_schedules (heart_warrior_id, medication_name, dose, times)
			 VALUES ($1, pgp_sym_encrypt('Aspirin', $2), pgp_sym_encrypt('100mg', $2), ARRAY['08:00','20:00'])
			 RETURNING id`,
			hwProfileID, testEncryptionKey,
		).Scan(&id)
	} else {
		err = pool.QueryRow(ctx,
			`INSERT INTO medication_schedules (heart_warrior_id, medication_name, dose, times)
			 VALUES ($1, 'Aspirin', '100mg', ARRAY['08:00','20:00']) RETURNING id`,
			hwProfileID,
		).Scan(&id)
	}
	if err != nil {
		t.Fatalf("seed schedule: %v", err)
	}
	return id
}

// TestGetAdherenceInstruction_OwnershipScoping is the regression test for the
// IDOR fix: before this fix, GetAdherenceInstruction took no caller identity
// at all, so any authenticated user could read any HW's dose instructions by
// guessing scheduleID. Covers both caller roles and the legitimate-access
// path, so a future regression trips at least one of these.
func TestGetAdherenceInstruction_OwnershipScoping(t *testing.T) {
	pool := testPool(t)
	svc := NewMedicationService(pool, testEncryptionKey)
	ctx := context.Background()

	_, hwAUserID, hwAProfileID := seedGuardianAndHW(t, pool)
	guardianBUserID, hwBUserID, _ := seedGuardianAndHW(t, pool)
	scheduleA := seedSchedule(t, pool, hwAProfileID)

	t.Run("unrelated HW cannot read another HW's schedule", func(t *testing.T) {
		_, err := svc.GetAdherenceInstruction(ctx, hwBUserID, model.RoleHeartWarrior, scheduleA)
		if err == nil {
			t.Fatal("expected ownership error, got nil")
		}
	})

	t.Run("unrelated Guardian cannot read another HW's schedule", func(t *testing.T) {
		_, err := svc.GetAdherenceInstruction(ctx, guardianBUserID, model.RoleGuardian, scheduleA)
		if !errors.Is(err, ErrNotLinkedToGuardian) {
			t.Fatalf("expected ErrNotLinkedToGuardian, got %v", err)
		}
	})

	t.Run("owning HW can read its own schedule", func(t *testing.T) {
		instr, err := svc.GetAdherenceInstruction(ctx, hwAUserID, model.RoleHeartWarrior, scheduleA)
		if err != nil {
			t.Fatalf("unexpected error: %v", err)
		}
		if instr == nil || instr.Action == "" {
			t.Fatalf("expected a populated instruction, got %+v", instr)
		}
	})
}

// TestCreateSchedule_MedicationNameDoseEncrypted is the NFR-05 regression
// test for medication_schedules: medication_name/dose must round-trip
// through CreateSchedule -> GetSchedules correctly, AND the raw stored
// bytes must not be the plaintext (the actual proof of "encrypted at
// rest", not just "round-trips through a no-op"). Gated on migration
// 014_encrypt_health_columns.sql — skips until Izuku applies it.
func TestCreateSchedule_MedicationNameDoseEncrypted(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()

	var dataType string
	err := pool.QueryRow(ctx,
		`SELECT data_type FROM information_schema.columns
		 WHERE table_name = 'medication_schedules' AND column_name = 'medication_name'`,
	).Scan(&dataType)
	if err != nil || dataType != "bytea" {
		t.Skip("migration 014_encrypt_health_columns.sql not applied yet on this DB — skipping")
	}

	svc := NewMedicationService(pool, testEncryptionKey)
	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)

	const wantName = "Clopidogrel"
	const wantDose = "75mg"

	created, err := svc.CreateSchedule(ctx, guardianUserID, hwProfileID,
		&model.CreateMedicationScheduleRequest{
			MedicationName: wantName,
			Dose:           wantDose,
			Times:          []string{"08:00"},
			// Gin's binding tags (required/oneof) aren't enforced on a
			// direct service call like this — the DB CHECK constraint on
			// meal_timing still is, so this must be a valid enum value.
			MealTiming: "anytime",
		})
	if err != nil {
		t.Fatalf("CreateSchedule: %v", err)
	}
	if created.MedicationName != wantName || created.Dose != wantDose {
		t.Errorf("CreateSchedule response = %q/%q, want %q/%q",
			created.MedicationName, created.Dose, wantName, wantDose)
	}

	var rawName []byte
	if err := pool.QueryRow(ctx,
		`SELECT medication_name FROM medication_schedules WHERE id = $1`, created.ID,
	).Scan(&rawName); err != nil {
		t.Fatalf("read raw medication_name: %v", err)
	}
	if string(rawName) == wantName {
		t.Error("medication_name stored as plaintext — NFR-05 not met")
	}

	schedules, err := svc.GetSchedules(ctx, guardianUserID, model.RoleGuardian, hwProfileID)
	if err != nil {
		t.Fatalf("GetSchedules: %v", err)
	}
	found := false
	for _, s := range schedules {
		if s.ID == created.ID {
			found = true
			if s.MedicationName != wantName || s.Dose != wantDose {
				t.Errorf("GetSchedules decrypted = %q/%q, want %q/%q",
					s.MedicationName, s.Dose, wantName, wantDose)
			}
		}
	}
	if !found {
		t.Error("created schedule not found in GetSchedules result")
	}
}

func TestValidateDoseTimes(t *testing.T) {
	cases := []struct {
		name    string
		times   []string
		wantErr bool
	}{
		{"valid slots", []string{"00:00", "08:30", "23:59"}, false},
		{"empty list", nil, false}, // min=1 is enforced by request binding
		{"hour out of range", []string{"24:00"}, true},
		{"minute out of range", []string{"08:60"}, true},
		{"not zero-padded", []string{"8:00"}, true},
		{"12h clock suffix", []string{"08:00 PM"}, true},
		{"not a time", []string{"pagi"}, true},
		{"one bad slot among good ones", []string{"08:00", "8.30"}, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			err := validateDoseTimes(tc.times)
			if (err != nil) != tc.wantErr {
				t.Fatalf("validateDoseTimes(%v) error = %v, wantErr %v", tc.times, err, tc.wantErr)
			}
			if err != nil && !errors.Is(err, ErrInvalidDoseTime) {
				t.Fatalf("expected ErrInvalidDoseTime, got %v", err)
			}
		})
	}
}

// TestUpdateDeleteSchedule_OwnershipScoping guards the D1 lesson on the write
// side: a Guardian must not be able to edit or delete another Guardian's
// patient's schedule by guessing its ID. Gated on migration 014 like the
// encryption test above (UpdateSchedule writes pgcrypto bytea).
func TestUpdateDeleteSchedule_OwnershipScoping(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()

	var dataType string
	err := pool.QueryRow(ctx,
		`SELECT data_type FROM information_schema.columns
		 WHERE table_name = 'medication_schedules' AND column_name = 'medication_name'`,
	).Scan(&dataType)
	if err != nil || dataType != "bytea" {
		t.Skip("migration 014_encrypt_health_columns.sql not applied yet on this DB — skipping")
	}

	svc := NewMedicationService(pool, testEncryptionKey)
	guardianA, _, hwAProfileID := seedGuardianAndHW(t, pool)
	guardianB, _, _ := seedGuardianAndHW(t, pool)
	scheduleA := seedSchedule(t, pool, hwAProfileID)

	edit := &model.CreateMedicationScheduleRequest{
		MedicationName: "Bisoprolol",
		Dose:           "5mg",
		Times:          []string{"07:00"},
		MealTiming:     "after_meal",
	}

	t.Run("unrelated Guardian cannot update", func(t *testing.T) {
		if _, err := svc.UpdateSchedule(ctx, guardianB, scheduleA, edit); !errors.Is(err, ErrMedicationScheduleNotFound) {
			t.Fatalf("expected ErrMedicationScheduleNotFound, got %v", err)
		}
	})

	t.Run("unrelated Guardian cannot delete", func(t *testing.T) {
		if err := svc.DeleteSchedule(ctx, guardianB, scheduleA); !errors.Is(err, ErrMedicationScheduleNotFound) {
			t.Fatalf("expected ErrMedicationScheduleNotFound, got %v", err)
		}
	})

	t.Run("owning Guardian updates", func(t *testing.T) {
		got, err := svc.UpdateSchedule(ctx, guardianA, scheduleA, edit)
		if err != nil {
			t.Fatalf("UpdateSchedule: %v", err)
		}
		if got.MedicationName != edit.MedicationName || got.Dose != edit.Dose ||
			len(got.Times) != 1 || got.Times[0] != "07:00" || got.MealTiming != edit.MealTiming {
			t.Fatalf("update not applied: %+v", got)
		}
		if got.FallRiskLevel != "none" {
			t.Errorf("omitted fall_risk_level must keep stored value, got %q", got.FallRiskLevel)
		}
	})

	t.Run("invalid dose time is rejected before any write", func(t *testing.T) {
		bad := *edit
		bad.Times = []string{"25:00"}
		if _, err := svc.UpdateSchedule(ctx, guardianA, scheduleA, &bad); !errors.Is(err, ErrInvalidDoseTime) {
			t.Fatalf("expected ErrInvalidDoseTime, got %v", err)
		}
	})

	t.Run("owning Guardian deletes, second delete is not found", func(t *testing.T) {
		if err := svc.DeleteSchedule(ctx, guardianA, scheduleA); err != nil {
			t.Fatalf("DeleteSchedule: %v", err)
		}
		if err := svc.DeleteSchedule(ctx, guardianA, scheduleA); !errors.Is(err, ErrMedicationScheduleNotFound) {
			t.Fatalf("expected ErrMedicationScheduleNotFound on repeat, got %v", err)
		}
	})
}
