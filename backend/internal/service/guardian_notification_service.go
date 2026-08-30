package service

import (
	"context"
	"log"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/jackc/pgx/v5/pgxpool"
)

type GuardianNotificationService struct {
	pool *pgxpool.Pool
}

func NewGuardianNotificationService(pool *pgxpool.Pool) *GuardianNotificationService {
	return &GuardianNotificationService{pool: pool}
}

// Create inserts a notification for the HW's linked Guardian. If the HW has
// no linked Guardian yet, this is a no-op (nothing to notify).
func (s *GuardianNotificationService) Create(ctx context.Context, hwID, notifType, title, detail string) {
	var guardianID *string
	err := s.pool.QueryRow(ctx,
		`SELECT guardian_id FROM heart_warrior_profiles WHERE id = $1`, hwID,
	).Scan(&guardianID)
	if err != nil || guardianID == nil {
		return
	}

	_, err = s.pool.Exec(ctx,
		`INSERT INTO guardian_notifications (guardian_id, hw_id, type, title, detail)
		 VALUES ($1, $2, $3, $4, $5)`,
		*guardianID, hwID, notifType, title, detail,
	)
	if err != nil {
		log.Printf("[GuardianNotification] Failed to create notification: %v", err)
	}
}

func (s *GuardianNotificationService) GetForGuardian(ctx context.Context, guardianUserID string) ([]model.GuardianNotification, error) {
	rows, err := s.pool.Query(ctx,
		`SELECT id, type, title, COALESCE(detail, ''), created_at, read_at
		 FROM guardian_notifications
		 WHERE guardian_id = $1
		 ORDER BY created_at DESC LIMIT 100`, guardianUserID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	notifications := []model.GuardianNotification{}
	for rows.Next() {
		var n model.GuardianNotification
		if err := rows.Scan(&n.ID, &n.Type, &n.Title, &n.Detail, &n.CreatedAt, &n.ReadAt); err != nil {
			return nil, err
		}
		notifications = append(notifications, n)
	}
	return notifications, nil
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
