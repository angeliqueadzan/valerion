package service

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

type ProfileService struct {
	pool          *pgxpool.Pool
	encryptionKey string
}

func NewProfileService(pool *pgxpool.Pool, encryptionKey string) *ProfileService {
	return &ProfileService{pool: pool, encryptionKey: encryptionKey}
}

// hwProfileColumns builds the SELECT/RETURNING column list for
// heart_warrior_profiles with primary_diagnosis/home_address/comorbidities/
// allergies decrypted via pgcrypto (NFR-05, migration 014). keyParam is the
// positional placeholder (e.g. "$2") the caller must also pass as a query
// argument — safe to reference the same $N four times in one query.
func hwProfileColumns(keyParam string) string {
	return fmt.Sprintf(`id, user_id, full_name, guardian_id, pairing_code, paired_at, age,
		pgp_sym_decrypt(primary_diagnosis, %s) AS primary_diagnosis,
		pgp_sym_decrypt(home_address, %s) AS home_address,
		pgp_sym_decrypt(comorbidities, %s) AS comorbidities,
		pgp_sym_decrypt(allergies, %s) AS allergies,
		created_at`, keyParam, keyParam, keyParam, keyParam)
}

// scanHWProfile reads a row produced by hwProfileColumns. comorbidities/
// allergies come back as a decrypted JSON array string (pgp_sym_decrypt
// only returns text/bytea, not a native array — see migration 014's doc
// comment), so they need one extra json.Unmarshal step here.
func scanHWProfile(row pgx.Row) (*model.HeartWarriorProfile, error) {
	var p model.HeartWarriorProfile
	var comorbidJSON, allergyJSON string
	err := row.Scan(
		&p.ID, &p.UserID, &p.FullName, &p.GuardianID, &p.PairingCode, &p.PairedAt,
		&p.Age, &p.PrimaryDiagnosis, &p.HomeAddress, &comorbidJSON, &allergyJSON, &p.CreatedAt,
	)
	if err != nil {
		return nil, err
	}
	p.Comorbidities = []string{}
	p.Allergies = []string{}
	if comorbidJSON != "" {
		if err := json.Unmarshal([]byte(comorbidJSON), &p.Comorbidities); err != nil {
			return nil, fmt.Errorf("decode comorbidities: %w", err)
		}
	}
	if allergyJSON != "" {
		if err := json.Unmarshal([]byte(allergyJSON), &p.Allergies); err != nil {
			return nil, fmt.Errorf("decode allergies: %w", err)
		}
	}
	return &p, nil
}

// CreateHeartWarriorProfile explicitly inserts an encrypted empty JSON array
// for comorbidities/allergies — migration 014 dropped their old DEFAULT '{}'
// (a text[] literal that can't auto-cast to the new bytea type), and a
// DEFAULT expression can't call current_setting('valerion.encryption_key')
// since that GUC is only ever set in the one-off migration session, never
// in the app's normal connections. So the Go side owns the empty-value case
// now instead of the database.
func (s *ProfileService) CreateHeartWarriorProfile(ctx context.Context, userID string, req *model.CreateHeartWarriorProfileRequest) (*model.HeartWarriorProfile, error) {
	p, err := scanHWProfile(s.pool.QueryRow(ctx, `
		INSERT INTO heart_warrior_profiles (user_id, full_name, comorbidities, allergies)
		VALUES ($1, $2, pgp_sym_encrypt('[]', $3), pgp_sym_encrypt('[]', $3))
		ON CONFLICT (user_id) DO UPDATE SET full_name = EXCLUDED.full_name
		RETURNING `+hwProfileColumns("$3"), userID, req.FullName, s.encryptionKey))
	if err != nil {
		return nil, fmt.Errorf("create heart warrior profile: %w", err)
	}
	return p, nil
}

func (s *ProfileService) CreateGuardianProfile(ctx context.Context, userID string, req *model.CreateGuardianProfileRequest) (*model.GuardianProfile, error) {
	var g model.GuardianProfile
	err := s.pool.QueryRow(ctx, `
		INSERT INTO guardian_profiles (user_id, full_name)
		VALUES ($1, $2)
		ON CONFLICT (user_id) DO UPDATE SET full_name = EXCLUDED.full_name
		RETURNING id, user_id, full_name, created_at`,
		userID, req.FullName,
	).Scan(&g.ID, &g.UserID, &g.FullName, &g.CreatedAt)
	if err != nil {
		return nil, fmt.Errorf("create guardian profile: %w", err)
	}
	return &g, nil
}

// GetProfile returns the profile matching the caller's role.
func (s *ProfileService) GetProfile(ctx context.Context, userID, role string) (any, error) {
	switch role {
	case model.RoleHeartWarrior:
		p, err := scanHWProfile(s.pool.QueryRow(ctx,
			`SELECT `+hwProfileColumns("$2")+` FROM heart_warrior_profiles WHERE user_id = $1`, userID, s.encryptionKey))
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, errors.New("profile not found")
		}
		return p, err
	case model.RoleGuardian:
		var g model.GuardianProfile
		err := s.pool.QueryRow(ctx,
			`SELECT id, user_id, full_name, created_at FROM guardian_profiles WHERE user_id = $1`, userID,
		).Scan(&g.ID, &g.UserID, &g.FullName, &g.CreatedAt)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, errors.New("profile not found")
		}
		return &g, err
	default:
		return nil, errors.New("no role selected")
	}
}

// GetHeartWarriorProfile returns the calling HW's own profile.
func (s *ProfileService) GetHeartWarriorProfile(ctx context.Context, hwUserID string) (*model.HeartWarriorProfile, error) {
	p, err := scanHWProfile(s.pool.QueryRow(ctx,
		`SELECT `+hwProfileColumns("$2")+` FROM heart_warrior_profiles WHERE user_id = $1`, hwUserID, s.encryptionKey))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, errors.New("profile not found")
	}
	if err != nil {
		return nil, fmt.Errorf("get heart warrior profile: %w", err)
	}
	return p, nil
}

// GetHeartWarriorProfileForGuardian returns one HW's health profile for a
// Guardian caller editing it (the "Edit Data Kesehatan" flow). heartWarriorID
// must be one of this Guardian's own linked HWs — ownership is checked
// before any data is returned, same pattern as UpdateHeartWarriorProfile.
func (s *ProfileService) GetHeartWarriorProfileForGuardian(ctx context.Context, guardianUserID, heartWarriorID string) (*model.HeartWarriorProfile, error) {
	if heartWarriorID == "" {
		return nil, errors.New("heart_warrior_id wajib diisi")
	}
	linked, err := isHeartWarriorLinkedToGuardian(ctx, s.pool, guardianUserID, heartWarriorID)
	if err != nil {
		return nil, err
	}
	if !linked {
		return nil, ErrNotLinkedToGuardian
	}

	p, err := scanHWProfile(s.pool.QueryRow(ctx,
		`SELECT `+hwProfileColumns("$2")+` FROM heart_warrior_profiles WHERE id = $1`, heartWarriorID, s.encryptionKey))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, errors.New("profile not found")
	}
	if err != nil {
		return nil, fmt.Errorf("get heart warrior profile for guardian: %w", err)
	}
	return p, nil
}

// UpdateHeartWarriorProfile applies the Guardian-filled health data form to
// one of the Guardian's linked HWs (AGENTS.md <pairing> step 6).
// heartWarriorID must be one of this Guardian's own linked HWs (a Guardian
// may have up to MaxHeartWarriorsPerGuardian of them) — ownership is checked
// before any write happens.
func (s *ProfileService) UpdateHeartWarriorProfile(ctx context.Context, guardianUserID, heartWarriorID string, req *model.UpdateHeartWarriorProfileRequest) (*model.HeartWarriorProfile, error) {
	if heartWarriorID == "" {
		return nil, errors.New("heart_warrior_id wajib diisi")
	}
	linked, err := isHeartWarriorLinkedToGuardian(ctx, s.pool, guardianUserID, heartWarriorID)
	if err != nil {
		return nil, err
	}
	if !linked {
		return nil, ErrNotLinkedToGuardian
	}
	hwID := heartWarriorID

	// Empty string means "not provided" — COALESCE keeps the stored name
	// (the phone placeholder until the Guardian fills the real one).
	var fullName *string
	if req.FullName != nil && *req.FullName != "" {
		fullName = req.FullName
	}

	// Comorbidities/Allergies are full-replace (see model.UpdateHeartWarriorProfileRequest
	// doc comment), not COALESCE — but a nil slice (field omitted from the
	// request JSON entirely) must not be sent as SQL NULL against a
	// NOT NULL column, so normalize to empty here. JSON-encoded because
	// the column is now an encrypted bytea blob, not a native array (NFR-05,
	// migration 014) — pgp_sym_encrypt only takes text/bytea.
	comorbidities := req.Comorbidities
	if comorbidities == nil {
		comorbidities = []string{}
	}
	allergies := req.Allergies
	if allergies == nil {
		allergies = []string{}
	}
	comorbidJSON, err := json.Marshal(comorbidities)
	if err != nil {
		return nil, fmt.Errorf("encode comorbidities: %w", err)
	}
	allergyJSON, err := json.Marshal(allergies)
	if err != nil {
		return nil, fmt.Errorf("encode allergies: %w", err)
	}

	// $8 (encryption key) is referenced 6 times: 2x to encrypt the SET
	// values (primary_diagnosis/home_address COALESCE still works —
	// pgp_sym_encrypt(NULL, key) is NULL, verified empirically, so "not
	// provided" still falls through to the existing value), 2x to encrypt
	// comorbidities/allergies (full-replace, no COALESCE), and 4x inside
	// hwProfileColumns's RETURNING decrypt. Repeating one positional
	// placeholder many times in one query is valid Postgres.
	p, err := scanHWProfile(s.pool.QueryRow(ctx, `
		UPDATE heart_warrior_profiles
		SET full_name         = COALESCE($1, full_name),
		    age               = COALESCE($2, age),
		    primary_diagnosis = COALESCE(pgp_sym_encrypt($3, $8), primary_diagnosis),
		    home_address      = COALESCE(pgp_sym_encrypt($4, $8), home_address),
		    comorbidities     = pgp_sym_encrypt($5, $8),
		    allergies         = pgp_sym_encrypt($6, $8)
		WHERE id = $7
		RETURNING `+hwProfileColumns("$8"),
		fullName, req.Age, req.PrimaryDiagnosis, req.HomeAddress,
		string(comorbidJSON), string(allergyJSON), hwID, s.encryptionKey))
	if err != nil {
		return nil, fmt.Errorf("update heart warrior profile: %w", err)
	}
	return p, nil
}
