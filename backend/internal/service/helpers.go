package service

import (
	"context"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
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

// ErrNotLinkedToGuardian is returned by any Guardian-facing, per-HW endpoint
// when the caller-supplied heart_warrior_id is missing, unknown, or belongs to
// a different Guardian. Handlers map it to 403 (not 404), to signal "this ID
// exists but isn't yours" without confirming or denying that it exists at all.
var ErrNotLinkedToGuardian = errors.New("heart warrior tidak terhubung ke guardian ini")

// isHeartWarriorLinkedToGuardian reports whether heartWarriorID is one of the
// (up to MaxHeartWarriorsPerGuardian) HWs currently linked to guardianUserID.
// Every endpoint that takes a caller-supplied heart_warrior_id must call this
// before touching that HW's data — never trust the ID on its own, since a
// Guardian could otherwise reach another Guardian's Heart Warrior by guessing
// or replaying an ID.
func isHeartWarriorLinkedToGuardian(ctx context.Context, pool *pgxpool.Pool, guardianUserID, heartWarriorID string) (bool, error) {
	var exists bool
	err := pool.QueryRow(ctx,
		`SELECT EXISTS(SELECT 1 FROM heart_warrior_profiles WHERE id = $1 AND guardian_id = $2)`,
		heartWarriorID, guardianUserID,
	).Scan(&exists)
	if err != nil {
		return false, err
	}
	return exists, nil
}

// listLinkedHeartWarriors returns every HW currently linked to guardianUserID,
// most recently paired first.
func listLinkedHeartWarriors(ctx context.Context, pool *pgxpool.Pool, guardianUserID string) ([]model.HeartWarriorSummary, error) {
	rows, err := pool.Query(ctx,
		`SELECT id, full_name, paired_at FROM heart_warrior_profiles
		 WHERE guardian_id = $1
		 ORDER BY paired_at DESC`, guardianUserID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	summaries := []model.HeartWarriorSummary{}
	for rows.Next() {
		var s model.HeartWarriorSummary
		var pairedAt *time.Time
		if err := rows.Scan(&s.HeartWarriorID, &s.FullName, &pairedAt); err != nil {
			return nil, err
		}
		if pairedAt != nil {
			s.PairedAt = *pairedAt
		}
		summaries = append(summaries, s)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	return summaries, nil
}
