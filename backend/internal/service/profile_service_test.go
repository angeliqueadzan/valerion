package service

import (
	"context"
	"reflect"
	"testing"

	"github.com/angelique/valerion-backend/internal/model"
)

// testEncryptionKey is a fixed key for this test's own encrypt+decrypt
// round trip only — it never reads data encrypted by a real deployment, so
// it does not need to match the real ENCRYPTION_KEY.
const testEncryptionKey = "test-encryption-key-not-for-production"

// TestUpdateHeartWarriorProfile_ComorbiditiesAllergiesRoundTrip is the
// regression test for the silent-data-loss bug discovered 2026-10-16: the
// Guardian's "Edit Data Kesehatan" form has always collected comorbidities
// and allergies, but neither the model nor the DB schema had a place to put
// them, so Gin silently dropped both fields on every submit. Also covers
// NFR-05 (migration 014): primary_diagnosis/home_address/comorbidities/
// allergies are now pgcrypto-encrypted bytea, not plaintext.
//
// Gated on data_type = 'bytea' (migration 014 applied), not just migration
// 013's existence — once 014 ships, every ProfileService query assumes
// bytea columns and errors with a type mismatch against the pre-014 TEXT[]
// schema, so this is an all-or-nothing cutover, unlike 012/013 which were
// backward-compatible. Skips (not fails) until Izuku applies it.
func TestUpdateHeartWarriorProfile_ComorbiditiesAllergiesRoundTrip(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()

	var dataType string
	err := pool.QueryRow(ctx,
		`SELECT data_type FROM information_schema.columns
		 WHERE table_name = 'heart_warrior_profiles' AND column_name = 'comorbidities'`,
	).Scan(&dataType)
	if err != nil || dataType != "bytea" {
		t.Skip("migration 014_encrypt_health_columns.sql not applied yet on this DB — skipping")
	}

	svc := NewProfileService(pool, testEncryptionKey)
	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)

	wantComorbidities := []string{"Diabetes", "Stroke"}
	wantAllergies := []string{"Penisilin", "Kacang"}
	wantDiagnosis := "Gagal Jantung"
	wantAddress := "Jl. Contoh No. 123, Bandung"

	updated, err := svc.UpdateHeartWarriorProfile(ctx, guardianUserID, hwProfileID,
		&model.UpdateHeartWarriorProfileRequest{
			PrimaryDiagnosis: &wantDiagnosis,
			HomeAddress:      &wantAddress,
			Comorbidities:    wantComorbidities,
			Allergies:        wantAllergies,
		})
	if err != nil {
		t.Fatalf("UpdateHeartWarriorProfile: %v", err)
	}
	if !reflect.DeepEqual(updated.Comorbidities, wantComorbidities) {
		t.Errorf("Comorbidities on update response = %v, want %v", updated.Comorbidities, wantComorbidities)
	}
	if !reflect.DeepEqual(updated.Allergies, wantAllergies) {
		t.Errorf("Allergies on update response = %v, want %v", updated.Allergies, wantAllergies)
	}
	if updated.PrimaryDiagnosis == nil || *updated.PrimaryDiagnosis != wantDiagnosis {
		t.Errorf("PrimaryDiagnosis on update response = %v, want %q", updated.PrimaryDiagnosis, wantDiagnosis)
	}
	if updated.HomeAddress == nil || *updated.HomeAddress != wantAddress {
		t.Errorf("HomeAddress on update response = %v, want %q", updated.HomeAddress, wantAddress)
	}

	// NFR-05 proof: the raw stored bytes must NOT be the plaintext — this
	// is what actually distinguishes "encrypted at rest" from "round-trips
	// correctly through a no-op function".
	var rawDiagnosis []byte
	if err := pool.QueryRow(ctx,
		`SELECT primary_diagnosis FROM heart_warrior_profiles WHERE id = $1`, hwProfileID,
	).Scan(&rawDiagnosis); err != nil {
		t.Fatalf("read raw primary_diagnosis: %v", err)
	}
	if string(rawDiagnosis) == wantDiagnosis {
		t.Error("primary_diagnosis stored as plaintext — NFR-05 not met")
	}
	if len(rawDiagnosis) == 0 {
		t.Error("primary_diagnosis empty after update — expected encrypted bytes")
	}

	// Read back independently (the actual bug was: write silently dropped,
	// so a round trip through a fresh read is the real proof).
	reread, err := svc.GetHeartWarriorProfileForGuardian(ctx, guardianUserID, hwProfileID)
	if err != nil {
		t.Fatalf("GetHeartWarriorProfileForGuardian: %v", err)
	}
	if !reflect.DeepEqual(reread.Comorbidities, wantComorbidities) {
		t.Errorf("Comorbidities on re-read = %v, want %v", reread.Comorbidities, wantComorbidities)
	}
	if !reflect.DeepEqual(reread.Allergies, wantAllergies) {
		t.Errorf("Allergies on re-read = %v, want %v", reread.Allergies, wantAllergies)
	}
	if reread.PrimaryDiagnosis == nil || *reread.PrimaryDiagnosis != wantDiagnosis {
		t.Errorf("PrimaryDiagnosis on re-read = %v, want %q", reread.PrimaryDiagnosis, wantDiagnosis)
	}
	if reread.HomeAddress == nil || *reread.HomeAddress != wantAddress {
		t.Errorf("HomeAddress on re-read = %v, want %q", reread.HomeAddress, wantAddress)
	}
}
