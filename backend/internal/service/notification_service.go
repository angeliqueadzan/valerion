package service

import (
	"context"
	"log"

	"firebase.google.com/go/v4/messaging"
	"github.com/jackc/pgx/v5/pgxpool"
)

// NotificationService wraps the Firebase Admin SDK for FCM dispatch. Everything
// after an intent label is deterministic Go — this is where alerts actually
// reach the Guardian's device.
type NotificationService struct {
	pool *pgxpool.Pool
	fcm  *messaging.Client // nil in dev mode
}

func NewNotificationService(pool *pgxpool.Pool, fcm *messaging.Client) *NotificationService {
	return &NotificationService{pool: pool, fcm: fcm}
}

// SendToUsers dispatches one FCM message per user that has a registered token.
//
// priority:
//   - "high"   -> high-priority Android message + visible notification
//     (Red Alert SOS, fall, guardian-linked info).
//   - "silent" -> data-only message, no notification block
//     (Yellow Alert; AGENTS.md <yellow-alert>: "silent push notification").
//   - other    -> normal priority + visible notification.
//
// In dev mode (no FCM client configured) the send is logged and skipped so the
// rest of the flow still works locally.
func (s *NotificationService) SendToUsers(ctx context.Context, userIDs []string, title, body string, data map[string]string, priority string) error {
	if len(userIDs) == 0 {
		return nil
	}

	rows, err := s.pool.Query(ctx,
		`SELECT fcm_token FROM users
		 WHERE id::text = ANY($1) AND fcm_token IS NOT NULL AND fcm_token <> ''`,
		userIDs,
	)
	if err != nil {
		return err
	}
	defer rows.Close()

	var tokens []string
	for rows.Next() {
		var t string
		if err := rows.Scan(&t); err != nil {
			return err
		}
		tokens = append(tokens, t)
	}
	if err := rows.Err(); err != nil {
		return err
	}

	if s.fcm == nil {
		log.Printf("[notification] DEV MODE — would send (priority=%s) %q / %q to %d device(s)", priority, title, body, len(tokens))
		return nil
	}

	for _, tok := range tokens {
		msg := &messaging.Message{Token: tok, Data: data}
		switch priority {
		case "silent":
			// Data-only: no Notification block, normal Android priority.
			msg.Android = &messaging.AndroidConfig{Priority: "normal"}
		case "high":
			msg.Notification = &messaging.Notification{Title: title, Body: body}
			msg.Android = &messaging.AndroidConfig{
				Priority:     "high",
				Notification: &messaging.AndroidNotification{ChannelID: "valerion_alerts"},
			}
		default:
			msg.Notification = &messaging.Notification{Title: title, Body: body}
			msg.Android = &messaging.AndroidConfig{Priority: "normal"}
		}

		if _, err := s.fcm.Send(ctx, msg); err != nil {
			// Best-effort per device — one bad token must not abort the rest.
			log.Printf("[notification] FCM send failed: %v", err)
		}
	}
	return nil
}
