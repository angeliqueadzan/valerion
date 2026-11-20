package service

import (
	"context"
	"errors"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

func ptr(s string) *string { return &s }

func TestNormalizeDrugClass(t *testing.T) {
	sixtyRunes := strings.Repeat("é", 60) // 2 bytes each: proves runes, not bytes
	cases := []struct {
		name    string
		in      *string
		want    *string
		wantErr bool
	}{
		{"omitted stays nil", nil, nil, false},
		{"blank becomes nil", ptr("   "), nil, false},
		{"trimmed", ptr("  Antihipertensi  "), ptr("Antihipertensi"), false},
		{"60 runes allowed", ptr(sixtyRunes), ptr(sixtyRunes), false},
		{"61 runes rejected", ptr(sixtyRunes + "é"), nil, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := normalizeDrugClass(tc.in)
			if (err != nil) != tc.wantErr {
				t.Fatalf("error = %v, wantErr %v", err, tc.wantErr)
			}
			if err != nil && !errors.Is(err, ErrDrugClassTooLong) {
				t.Fatalf("expected ErrDrugClassTooLong, got %v", err)
			}
			switch {
			case tc.want == nil && got != nil:
				t.Fatalf("got %q, want nil", *got)
			case tc.want != nil && got == nil:
				t.Fatalf("got nil, want %q", *tc.want)
			case tc.want != nil && *got != *tc.want:
				t.Fatalf("got %q, want %q", *got, *tc.want)
			}
		})
	}
}

// skipUnlessDrugClassColumn gates on migration 018 being applied. Without this
// the tests would fail on "column does not exist" instead of skipping, the same
// pattern used for migration 014 elsewhere in this package.
func skipUnlessDrugClassColumn(t *testing.T, pool *pgxpool.Pool) {
	t.Helper()
	var dataType string
	err := pool.QueryRow(context.Background(),
		`SELECT data_type FROM information_schema.columns
		 WHERE table_name = 'medication_schedules' AND column_name = 'drug_class'`,
	).Scan(&dataType)
	if err != nil || dataType != "bytea" {
		t.Skip("migration 018_medication_drug_class.sql not applied yet on this DB — skipping")
	}
}

// TestDrugClass_RoundTripAndFullReplace covers FR-09 from the database side:
// the value round-trips through CreateSchedule/GetSchedules, the raw bytes are
// not plaintext, and an update that omits drug_class clears it (decision:
// full replace, 2026-11-17).
func TestDrugClass_RoundTripAndFullReplace(t *testing.T) {
	pool := testPool(t)
	skipUnlessDrugClassColumn(t, pool)
	ctx := context.Background()
	svc := NewMedicationService(pool, testEncryptionKey)

	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)

	const wantClass = "Antihipertensi"
	created, err := svc.CreateSchedule(ctx, guardianUserID, hwProfileID,
		&model.CreateMedicationScheduleRequest{
			MedicationName: "Bisoprolol",
			Dose:           "5mg",
			Times:          []string{"08:00"},
			MealTiming:     "after_meal",
			FallRiskLevel:  "medium",
			DrugClass:      ptr("  " + wantClass + "  "),
		})
	if err != nil {
		t.Fatalf("CreateSchedule: %v", err)
	}
	if created.DrugClass == nil || *created.DrugClass != wantClass {
		t.Fatalf("created drug_class = %v, want %q", created.DrugClass, wantClass)
	}
	if created.FallRiskLevel != "medium" {
		t.Errorf("fall_risk_level = %q, want medium", created.FallRiskLevel)
	}

	var raw []byte
	if err := pool.QueryRow(ctx,
		`SELECT drug_class FROM medication_schedules WHERE id = $1`, created.ID,
	).Scan(&raw); err != nil {
		t.Fatalf("read raw drug_class: %v", err)
	}
	if string(raw) == wantClass {
		t.Error("drug_class stored as plaintext — NFR-05 not met")
	}

	schedules, err := svc.GetSchedules(ctx, guardianUserID, model.RoleGuardian, hwProfileID)
	if err != nil {
		t.Fatalf("GetSchedules: %v", err)
	}
	if len(schedules) != 1 || schedules[0].DrugClass == nil ||
		*schedules[0].DrugClass != wantClass {
		t.Fatalf("GetSchedules drug_class = %+v, want %q", schedules, wantClass)
	}

	updated, err := svc.UpdateSchedule(ctx, guardianUserID, created.ID,
		&model.CreateMedicationScheduleRequest{
			MedicationName: "Bisoprolol",
			Dose:           "5mg",
			Times:          []string{"08:00"},
			MealTiming:     "after_meal",
			DrugClass:      ptr("Beta blocker"),
		})
	if err != nil {
		t.Fatalf("UpdateSchedule with drug_class: %v", err)
	}
	if updated.DrugClass == nil || *updated.DrugClass != "Beta blocker" {
		t.Fatalf("updated drug_class = %v, want Beta blocker", updated.DrugClass)
	}
	// Existing semantics: an omitted fall_risk_level keeps the stored value.
	if updated.FallRiskLevel != "medium" {
		t.Errorf("omitted fall_risk_level must keep stored value, got %q", updated.FallRiskLevel)
	}

	cleared, err := svc.UpdateSchedule(ctx, guardianUserID, created.ID,
		&model.CreateMedicationScheduleRequest{
			MedicationName: "Bisoprolol",
			Dose:           "5mg",
			Times:          []string{"08:00"},
			MealTiming:     "after_meal",
		})
	if err != nil {
		t.Fatalf("UpdateSchedule without drug_class: %v", err)
	}
	if cleared.DrugClass != nil {
		t.Fatalf("omitted drug_class must clear it (full replace), got %q", *cleared.DrugClass)
	}
}

// TestCreateSchedule_DrugClassOptional proves the new column does not make the
// field mandatory: a schedule without "golongan" is still valid and reads back
// as nil, matching every row created before migration 018.
func TestCreateSchedule_DrugClassOptional(t *testing.T) {
	pool := testPool(t)
	skipUnlessDrugClassColumn(t, pool)
	ctx := context.Background()
	svc := NewMedicationService(pool, testEncryptionKey)

	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)

	created, err := svc.CreateSchedule(ctx, guardianUserID, hwProfileID,
		&model.CreateMedicationScheduleRequest{
			MedicationName: "Amlodipine",
			Dose:           "10mg",
			Times:          []string{"20:00"},
			MealTiming:     "anytime",
		})
	if err != nil {
		t.Fatalf("CreateSchedule without drug_class: %v", err)
	}
	if created.DrugClass != nil {
		t.Fatalf("drug_class = %q, want nil", *created.DrugClass)
	}
}
