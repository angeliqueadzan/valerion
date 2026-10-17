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
//
// A Guardian can now be linked to more than one HW (MaxHeartWarriorsPerGuardian),
// so "am I paired at all" is no longer answerable with a single row — that
// question is answered by GET /guardian/heart-warriors (empty list = not
// paired) instead. This Guardian branch answers a different, narrower
// question — "is this specific heart_warrior_id one of mine, and what's its
// name" — so heartWarriorID is required and ownership is checked before any
// data is returned.
func (s *PairingService) GetStatus(ctx context.Context, userID, role, heartWarriorID string) (*model.PairingStatus, error) {
	switch role {
	case model.RoleGuardian:
		if heartWarriorID == "" {
			return nil, errors.New("heart_warrior_id wajib diisi")
		}
		linked, err := isHeartWarriorLinkedToGuardian(ctx, s.pool, userID, heartWarriorID)
		if err != nil {
			return nil, err
		}
		if !linked {
			return nil, ErrNotLinkedToGuardian
		}
		var fullName string
		err = s.pool.QueryRow(ctx,
			`SELECT full_name FROM heart_warrior_profiles WHERE id = $1`, heartWarriorID,
		).Scan(&fullName)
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
