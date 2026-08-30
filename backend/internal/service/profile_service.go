package service

import (
	"context"
	"errors"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

type ProfileService struct {
	pool *pgxpool.Pool
}

func NewProfileService(pool *pgxpool.Pool) *ProfileService {
	return &ProfileService{pool: pool}
}

const hwProfileColumns = `id, user_id, full_name, guardian_id, pairing_code, paired_at, age, primary_diagnosis, home_address, created_at`

func scanHWProfile(row pgx.Row) (*model.HeartWarriorProfile, error) {
	var p model.HeartWarriorProfile
	err := row.Scan(
		&p.ID, &p.UserID, &p.FullName, &p.GuardianID, &p.PairingCode, &p.PairedAt,
		&p.Age, &p.PrimaryDiagnosis, &p.HomeAddress, &p.CreatedAt,
	)
	if err != nil {
		return nil, err
	}
	return &p, nil
}

func (s *ProfileService) CreateHeartWarriorProfile(ctx context.Context, userID string, req *model.CreateHeartWarriorProfileRequest) (*model.HeartWarriorProfile, error) {
	p, err := scanHWProfile(s.pool.QueryRow(ctx, `
		INSERT INTO heart_warrior_profiles (user_id, full_name)
		VALUES ($1, $2)
		ON CONFLICT (user_id) DO UPDATE SET full_name = EXCLUDED.full_name
		RETURNING `+hwProfileColumns, userID, req.FullName))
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
			`SELECT `+hwProfileColumns+` FROM heart_warrior_profiles WHERE user_id = $1`, userID))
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
		`SELECT `+hwProfileColumns+` FROM heart_warrior_profiles WHERE user_id = $1`, hwUserID))
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, errors.New("profile not found")
	}
	if err != nil {
		return nil, fmt.Errorf("get heart warrior profile: %w", err)
	}
	return p, nil
}

// UpdateHeartWarriorProfile applies the Guardian-filled health data form to the
// Guardian's linked HW (AGENTS.md <pairing> step 6).
func (s *ProfileService) UpdateHeartWarriorProfile(ctx context.Context, guardianUserID string, req *model.UpdateHeartWarriorProfileRequest) (*model.HeartWarriorProfile, error) {
	hwID, err := linkedHeartWarriorProfileID(ctx, s.pool, guardianUserID)
	if err != nil {
		return nil, err
	}

	p, err := scanHWProfile(s.pool.QueryRow(ctx, `
		UPDATE heart_warrior_profiles
		SET age               = COALESCE($1, age),
		    primary_diagnosis = COALESCE($2, primary_diagnosis),
		    home_address      = COALESCE($3, home_address)
		WHERE id = $4
		RETURNING `+hwProfileColumns,
		req.Age, req.PrimaryDiagnosis, req.HomeAddress, hwID))
	if err != nil {
		return nil, fmt.Errorf("update heart warrior profile: %w", err)
	}
	return p, nil
}
