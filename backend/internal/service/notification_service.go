package service

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"log"
	"time"

	"firebase.google.com/go/v4/messaging"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Android notification channels used by every alert. They are created
// explicitly by the app (NotificationChannels.kt); FCM never creates one.
//
// ChannelAlerts carries the "_v2" suffix on purpose: an Android channel is
// immutable after creation, and on a device where FCM once auto-created
// "valerion_alerts" with default importance, re-creating it under the same ID
// cannot raise it. A new ID guarantees the HIGH settings take effect.
const (
	ChannelAlerts = "valerion_alerts_v2"
	ChannelYellow = "valerion_yellow"
	// ChannelInfo carries calm, informational pushes (the patient logged out,
	// turned location off). It is its own channel so these never inherit the
	// SOS alarm sound or heads-up behaviour of ChannelAlerts.
	ChannelInfo = "valerion_info"
)

// fcmSender is the narrow slice of messaging.Client this service needs,
// declared here at the consumer so tests can substitute a fake and a failure
// per token can be asserted without a network.
type fcmSender interface {
	Send(ctx context.Context, msg *messaging.Message) (string, error)
}

// notificationRecipient is one device an alert is dispatched to.
type notificationRecipient struct {
	userID string
	token  string
}

// NotificationService wraps the Firebase Admin SDK for FCM dispatch. Everything
// after an intent label is deterministic Go — this is where alerts actually
// reach the Guardian's device.
type NotificationService struct {
	pool *pgxpool.Pool
	fcm  fcmSender // nil in dev mode
}

func NewNotificationService(pool *pgxpool.Pool, fcm *messaging.Client) *NotificationService {
	// A nil *messaging.Client must become a nil interface, not a non-nil
	// interface holding a nil pointer — otherwise dev mode would call into it.
	var sender fcmSender
	if fcm != nil {
		sender = fcm
	}
	return &NotificationService{pool: pool, fcm: sender}
}

// SendToUsers dispatches one FCM message per user that has a registered token.
//
// hwID is the Heart Warrior profile the alert is about, or "" for
// account-level messages (pairing). It is part of the envelope so the Guardian
// client can route/group alerts without guessing from the title.
//
// priority:
//   - "high"   -> high-priority Android message + visible, sounding notification
//     (Red Alert SOS, fall, guardian-linked info).
//   - "silent" -> visible but soundless notification on a separate channel
//     (Yellow Alert; AGENTS.md <yellow-alert>). Deliberately NOT data-only:
//     the app does not render data-only pushes in the background, so a
//     data-only Yellow Alert is a feature that never surfaces (FR-07).
//   - "info"   -> normal priority, visible, on the calm ChannelInfo (patient
//     logged out / turned location off). Never an alarm.
//   - other    -> normal priority + visible notification.
//
// In dev mode (no FCM client configured) the send is logged and skipped so the
// rest of the flow still works locally.
func (s *NotificationService) SendToUsers(ctx context.Context, userIDs []string, hwID, title, body string, data map[string]string, priority string) error {
	if len(userIDs) == 0 {
		return nil
	}

	rows, err := s.pool.Query(ctx,
		`SELECT id::text, fcm_token FROM users
		 WHERE id::text = ANY($1) AND fcm_token IS NOT NULL AND fcm_token <> ''`,
		userIDs,
	)
	if err != nil {
		return err
	}
	defer rows.Close()

	recipients := make([]notificationRecipient, 0, len(userIDs))
	for rows.Next() {
		var r notificationRecipient
		if err := rows.Scan(&r.userID, &r.token); err != nil {
			return err
		}
		recipients = append(recipients, r)
	}
	if err := rows.Err(); err != nil {
		return err
	}

	if s.fcm == nil {
		log.Printf("[notification] DEV MODE — would send (priority=%s) %q / %q to %d device(s)", priority, title, body, len(recipients))
		return nil
	}

	s.dispatch(ctx, recipients, hwID, title, body, data, priority)
	return nil
}

// dispatch sends one message per recipient and isolates failures: one dead
// token must never stop delivery to the other Guardians on the same alert.
func (s *NotificationService) dispatch(ctx context.Context, recipients []notificationRecipient, hwID, title, body string, data map[string]string, priority string) {
	for _, r := range recipients {
		msg := buildMessage(r.token, hwID, title, body, data, priority)
		if _, err := s.fcm.Send(ctx, msg); err != nil {
			// Never log the token: FCM errors often echo it back verbatim.
			log.Printf("[notification] FCM send failed user=%s token_suffix=%s category=%s",
				r.userID, tokenSuffix(r.token), fcmErrorCategory(err))
		}
	}
}

// buildMessage is the single place that decides the wire shape of an alert, so
// the envelope cannot be forgotten at a call site and the shape is unit-tested
// without a database or network.
func buildMessage(token, hwID, title, body string, data map[string]string, priority string) *messaging.Message {
	msg := &messaging.Message{
		Token: token,
		Data:  withEnvelope(data, title, body, hwID),
	}
	switch priority {
	case "data":
		// Invisible, high-priority data message: wakes the HW device so it
		// can re-sync its local medication alarms. No Notification block on
		// purpose — the user never sees this one.
		msg.Android = &messaging.AndroidConfig{Priority: "high"}
	case "silent":
		// FR-07: inaudible, but still VISIBLE. A Notification block is what
		// makes Android post it while the app is backgrounded or killed.
		msg.Notification = &messaging.Notification{Title: title, Body: body}
		msg.Android = &messaging.AndroidConfig{
			Priority:     "normal",
			Notification: &messaging.AndroidNotification{ChannelID: ChannelYellow},
		}
	case "info":
		// Visible in the shade, normal priority, no alarm: "good to know", not
		// "act now" (patient logged out / location off).
		msg.Notification = &messaging.Notification{Title: title, Body: body}
		msg.Android = &messaging.AndroidConfig{
			Priority:     "normal",
			Notification: &messaging.AndroidNotification{ChannelID: ChannelInfo},
		}
	case "high":
		msg.Notification = &messaging.Notification{Title: title, Body: body}
		msg.Android = &messaging.AndroidConfig{
			Priority:     "high",
			Notification: &messaging.AndroidNotification{ChannelID: ChannelAlerts},
		}
	default:
		msg.Notification = &messaging.Notification{Title: title, Body: body}
		msg.Android = &messaging.AndroidConfig{Priority: "normal"}
	}
	return msg
}

// withEnvelope completes the payload with what the client needs to order,
// de-duplicate and render a message (FR-06/FR-07). Values already set by the
// caller win, so an event-specific hw_id or an explicit timestamp is not
// overwritten.
func withEnvelope(data map[string]string, title, body, hwID string) map[string]string {
	out := make(map[string]string, len(data)+6)
	for k, v := range data {
		out[k] = v
	}
	if _, ok := out["event_id"]; !ok {
		out["event_id"] = newEventID()
	}
	if _, ok := out["occurred_at"]; !ok {
		out["occurred_at"] = time.Now().UTC().Format(time.RFC3339)
	}
	if _, ok := out["title"]; !ok {
		out["title"] = title
	}
	if _, ok := out["body"]; !ok {
		out["body"] = body
	}
	if hwID != "" {
		if _, ok := out["hw_id"]; !ok {
			out["hw_id"] = hwID
		}
	}
	return out
}

// newEventID is a random 128-bit hex id. Unique per dispatch, so a re-sent
// push can be recognised and not displayed twice; no new dependency needed.
func newEventID() string {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("t%d", time.Now().UnixNano())
	}
	return hex.EncodeToString(b[:])
}

func tokenSuffix(token string) string {
	if len(token) <= 6 {
		return "short"
	}
	return token[len(token)-6:]
}

// fcmErrorCategory classifies a send failure without its raw text, which
// commonly contains the registration token (AGENTS.md §5, NFR-11).
func fcmErrorCategory(err error) string {
	switch {
	case messaging.IsUnregistered(err):
		return "unregistered"
	case messaging.IsInvalidArgument(err):
		return "invalid_argument"
	case messaging.IsSenderIDMismatch(err):
		return "sender_id_mismatch"
	case messaging.IsQuotaExceeded(err):
		return "quota_exceeded"
	case messaging.IsThirdPartyAuthError(err):
		return "third_party_auth"
	case messaging.IsUnavailable(err):
		return "unavailable"
	default:
		return "other"
	}
}
