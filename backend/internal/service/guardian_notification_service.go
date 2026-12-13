package service

import (
	"context"
	"errors"
	"fmt"
	"sort"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

// LowBatteryThreshold and lowBatteryRepeatWindow are product defaults, not
// research variables: a Guardian gets one warning per 6 hours while the HW's
// battery stays low, instead of one per location PATCH (every 1-5 minutes).
// LowBatteryThreshold is exported because the PATCH handler gates the call on
// the same number (audit M-9: two sources for one threshold will drift).
const (
	LowBatteryThreshold    = 15
	lowBatteryRepeatWindow = "6 hours"
)

type GuardianNotificationService struct {
	pool *pgxpool.Pool
	// encryptionKey decrypts medication_name when deriving missed doses
	// (migration 014 stores it as pgcrypto bytea).
	encryptionKey string
}

func NewGuardianNotificationService(pool *pgxpool.Pool, encryptionKey string) *GuardianNotificationService {
	return &GuardianNotificationService{pool: pool, encryptionKey: encryptionKey}
}

// Create inserts a notification for the HW's linked Guardian. A HW with no
// Guardian is a no-op (nothing to notify), not an error.
//
// It returns the insert error instead of only logging it: a CHECK violation
// (the original FR-08 bug) used to be invisible to every caller. Callers must
// still treat a failure as non-fatal on the alert path.
func (s *GuardianNotificationService) Create(ctx context.Context, hwID, notifType, title, detail string) error {
	var guardianID *string
	err := s.pool.QueryRow(ctx,
		`SELECT guardian_id FROM heart_warrior_profiles WHERE id = $1`, hwID,
	).Scan(&guardianID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("resolve guardian for hw %s: %w", hwID, err)
	}
	if guardianID == nil {
		return nil
	}

	if _, err := s.pool.Exec(ctx,
		`INSERT INTO guardian_notifications (guardian_id, hw_id, type, title, detail)
		 VALUES ($1, $2, $3, $4, $5)`,
		*guardianID, hwID, notifType, title, detail,
	); err != nil {
		return fmt.Errorf("insert guardian notification (%s): %w", notifType, err)
	}
	return nil
}

// MaybeNotifyLowBattery records a low-battery event for the Guardian when the
// HW's reported level is at or below 15%.
//
// The 6-hour dedupe is one atomic INSERT ... WHERE NOT EXISTS, so two location
// PATCHes racing each other cannot produce two rows. hw_locations is the
// source of truth for battery; the client never writes this notification type.
func (s *GuardianNotificationService) MaybeNotifyLowBattery(ctx context.Context, hwUserID string, level int) error {
	if level > LowBatteryThreshold {
		return nil
	}

	var hwID, fullName string
	var guardianID *string
	err := s.pool.QueryRow(ctx,
		`SELECT id, guardian_id, full_name FROM heart_warrior_profiles WHERE user_id = $1`,
		hwUserID,
	).Scan(&hwID, &guardianID, &fullName)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("resolve heart warrior for low battery: %w", err)
	}
	if guardianID == nil {
		return nil
	}

	// Type and interval are compile-time constants (not user input), inlined so
	// the type literal is not a parameter: reusing one placeholder in both the
	// INSERT target list and a `type = $n` comparison makes Postgres deduce
	// conflicting types for it.
	detail := fmt.Sprintf("%s: baterai %d%%. Minta Heart Warrior mengisi daya.", fullName, level)
	if _, err := s.pool.Exec(ctx, `
		INSERT INTO guardian_notifications (guardian_id, hw_id, type, title, detail)
		SELECT $1, $2, '`+model.NotificationLowBattery+`', $3, $4
		WHERE NOT EXISTS (
			SELECT 1 FROM guardian_notifications
			WHERE hw_id = $2 AND type = '`+model.NotificationLowBattery+`'
			  AND created_at > NOW() - INTERVAL '`+lowBatteryRepeatWindow+`'
		)`,
		*guardianID, hwID, "Baterai Heart Warrior lemah", detail,
	); err != nil {
		return fmt.Errorf("insert low-battery notification: %w", err)
	}
	return nil
}

// GetForGuardian returns the Guardian's inbox: stored events, the derived
// "missed dose" list, and the unread count of stored events only.
func (s *GuardianNotificationService) GetForGuardian(ctx context.Context, guardianUserID string) (*model.GuardianNotificationFeed, error) {
	rows, err := s.pool.Query(ctx,
		`SELECT gn.id, COALESCE(gn.hw_id::text, ''), COALESCE(hp.full_name, ''),
		        gn.type, gn.title, COALESCE(gn.detail, ''), gn.created_at, gn.read_at
		 FROM guardian_notifications gn
		 LEFT JOIN heart_warrior_profiles hp ON hp.id = gn.hw_id
		 WHERE gn.guardian_id = $1
		 ORDER BY gn.created_at DESC LIMIT 100`, guardianUserID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	feed := &model.GuardianNotificationFeed{
		Data:    []model.GuardianNotification{},
		Derived: []model.DerivedMissedDose{},
	}
	for rows.Next() {
		var n model.GuardianNotification
		if err := rows.Scan(&n.ID, &n.HWID, &n.HWName, &n.Type, &n.Title, &n.Detail, &n.CreatedAt, &n.ReadAt); err != nil {
			return nil, err
		}
		feed.Data = append(feed.Data, n)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	if err := s.pool.QueryRow(ctx,
		`SELECT COUNT(*) FROM guardian_notifications
		 WHERE guardian_id = $1 AND read_at IS NULL`, guardianUserID,
	).Scan(&feed.UnreadCount); err != nil {
		return nil, err
	}

	derived, err := s.missedDosesLast7Days(ctx, guardianUserID)
	if err != nil {
		return nil, err
	}
	feed.Derived = derived

	return feed, nil
}

// missedDosesLast7Days derives missed slots for every HW linked to the
// Guardian (at most 3). Nothing is written: decision D3 keeps "missed" out of
// the database, and FR-08's "dosis terlewat" category is therefore read-only.
func (s *GuardianNotificationService) missedDosesLast7Days(ctx context.Context, guardianUserID string) ([]model.DerivedMissedDose, error) {
	rows, err := s.pool.Query(ctx,
		`SELECT id, COALESCE(full_name, '') FROM heart_warrior_profiles WHERE guardian_id = $1`, guardianUserID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	type hwRef struct {
		id   string
		name string
	}
	hws := []hwRef{}
	for rows.Next() {
		var h hwRef
		if err := rows.Scan(&h.id, &h.name); err != nil {
			return nil, err
		}
		hws = append(hws, h)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	now := nowWIB()
	from := startOfDay(now).AddDate(0, 0, -6) // today + 6 previous days

	out := []model.DerivedMissedDose{}
	for _, hw := range hws {
		schedules, records, err := loadAdherenceInputs(ctx, s.pool, s.encryptionKey, hw.id, from)
		if err != nil {
			return nil, err
		}
		for _, d := range DeriveDoseStatuses(from, now, now, schedules, records, missedGrace) {
			if d.Status != model.AdherenceMissed {
				continue
			}
			out = append(out, model.DerivedMissedDose{
				ScheduleID:     d.ScheduleID,
				HeartWarriorID: d.HeartWarriorID,
				HWName:         hw.name,
				MedicationName: d.MedicationName,
				SlotAt:         d.SlotAt,
			})
		}
	}

	// Newest first; the UI shows a short "needs attention" list, not a log.
	sort.Slice(out, func(i, j int) bool { return out[i].SlotAt.After(out[j].SlotAt) })
	if len(out) > 20 {
		out = out[:20]
	}
	return out, nil
}

func (s *GuardianNotificationService) MarkRead(ctx context.Context, guardianUserID, notificationID string) error {
	_, err := s.pool.Exec(ctx,
		`UPDATE guardian_notifications SET read_at = NOW()
		 WHERE id = $1 AND guardian_id = $2 AND read_at IS NULL`,
		notificationID, guardianUserID,
	)
	return err
}

func (s *GuardianNotificationService) MarkAllRead(ctx context.Context, guardianUserID string) error {
	_, err := s.pool.Exec(ctx,
		`UPDATE guardian_notifications SET read_at = NOW()
		 WHERE guardian_id = $1 AND read_at IS NULL`,
		guardianUserID,
	)
	return err
}
