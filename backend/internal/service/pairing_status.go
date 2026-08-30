package service

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"

	"github.com/angelique/valerion-backend/internal/model"
)

// GetStatus reports whether the caller is currently paired.
//
// Added during post-data-loss reconstruction: the recovered router.go
// registers GET /pairing/status, but the recovered pairing_service.go /
// pairing_handler.go did not carry this method. Kept in a separate file so the
// recovered files stay untouched.
func (s *PairingService) GetStatus(ctx context.Context, userID, role string) (*model.PairingStatus, error) {
	switch role {
	case model.RoleGuardian:
		var fullName string
		err := s.pool.QueryRow(ctx,
			`SELECT full_name FROM heart_warrior_profiles WHERE guardian_id = $1`, userID,
		).Scan(&fullName)
		if errors.Is(err, pgx.ErrNoRows) {
			return &model.PairingStatus{Paired: false}, nil
		}
		if err != nil {
			return nil, err
		}
		return &model.PairingStatus{Paired: true, FullName: &fullName}, nil

	case model.RoleHeartWarrior:
		var guardianID, code *string
		err := s.pool.QueryRow(ctx,
			`SELECT guardian_id, pairing_code FROM heart_warrior_profiles WHERE user_id = $1`, userID,
		).Scan(&guardianID, &code)
		if errors.Is(err, pgx.ErrNoRows) {
			return &model.PairingStatus{Paired: false}, nil
		}
		if err != nil {
			return nil, err
		}
		return &model.PairingStatus{Paired: guardianID != nil, Code: code}, nil

	default:
		return &model.PairingStatus{Paired: false}, nil
	}
}
