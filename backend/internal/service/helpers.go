package service

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// nullIfEmpty maps "" to a nil *string so an empty value is stored as SQL NULL.
func nullIfEmpty(s string) *string {
	if s == "" {
		return nil
	}
	return &s
}

// heartWarriorProfileIDForUser resolves heart_warrior_profiles.id for a HW's
// users.id. Used wherever an endpoint is called by the HW themselves.
func heartWarriorProfileIDForUser(ctx context.Context, pool *pgxpool.Pool, hwUserID string) (string, error) {
	var id string
	err := pool.QueryRow(ctx,
		`SELECT id FROM heart_warrior_profiles WHERE user_id = $1`, hwUserID,
	).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", errors.New("heart warrior profile not found")
	}
	if err != nil {
		return "", err
	}
	return id, nil
}

// linkedHeartWarriorProfileID resolves the heart_warrior_profiles.id of the HW
// linked to this Guardian (by heart_warrior_profiles.guardian_id -> users.id).
func linkedHeartWarriorProfileID(ctx context.Context, pool *pgxpool.Pool, guardianUserID string) (string, error) {
	var id string
	err := pool.QueryRow(ctx,
		`SELECT id FROM heart_warrior_profiles WHERE guardian_id = $1`, guardianUserID,
	).Scan(&id)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", errors.New("no linked heart warrior found")
	}
	if err != nil {
		return "", err
	}
	return id, nil
}
