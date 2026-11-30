package service

import (
	"context"
	"errors"
	"testing"
	"time"

	"firebase.google.com/go/v4/messaging"
)

// S-06: the payload shape and the notification blocks are the contract with the
// Guardian app, so they are asserted here rather than only on a device.

func TestBuildMessageHighPriority(t *testing.T) {
	msg := buildMessage("tok", "hw-1", "SOS Darurat", "Budi membutuhkan bantuan",
		map[string]string{"type": "sos"}, "high")

	if msg.Notification == nil {
		t.Fatal("high priority must carry a Notification block, or nothing is displayed")
	}
	if got := msg.Android.Notification.ChannelID; got != ChannelAlerts {
		t.Errorf("channel = %q, want %q", got, ChannelAlerts)
	}
	if got := msg.Android.Priority; got != "high" {
		t.Errorf("android priority = %q, want high", got)
	}
}

func TestBuildMessageSilentPriorityIsVisible(t *testing.T) {
	msg := buildMessage("tok", "hw-1", "Yellow Alert", "Budi melaporkan gejala",
		map[string]string{"type": "yellow_alert"}, "silent")

	if msg.Notification == nil {
		t.Fatal("silent must still carry a Notification block: FR-07 requires a visible, soundless alert")
	}
	if got := msg.Android.Notification.ChannelID; got != ChannelYellow {
		t.Errorf("channel = %q, want %q", got, ChannelYellow)
	}
	if got := msg.Android.Priority; got != "normal" {
		t.Errorf("android priority = %q, want normal", got)
	}
}

// A logout / location-off notice must be calm: visible, normal priority, and on
// its own channel. If it ever landed on ChannelAlerts the Guardian's phone would
// sound the SOS alarm for "Budi logged out".
func TestBuildMessageInfoIsCalm(t *testing.T) {
	msg := buildMessage("tok", "hw-1", "Heart Warrior keluar", "Budi keluar dari aplikasi",
		map[string]string{"type": "hw_logged_out"}, "info")

	if msg.Notification == nil {
		t.Fatal("info must carry a Notification block or it is never displayed")
	}
	if got := msg.Android.Notification.ChannelID; got != ChannelInfo {
		t.Errorf("channel = %q, want %q", got, ChannelInfo)
	}
	if msg.Android.Notification.ChannelID == ChannelAlerts {
		t.Error("an info notice must never use the SOS alarm channel")
	}
	if got := msg.Android.Priority; got != "normal" {
		t.Errorf("android priority = %q, want normal", got)
	}
}

func TestEnvelopeOnEveryVariant(t *testing.T) {
	for _, priority := range []string{"high", "silent", "info", "other"} {
		t.Run(priority, func(t *testing.T) {
			msg := buildMessage("tok", "hw-1", "Judul", "Isi",
				map[string]string{"type": "sos"}, priority)

			for _, key := range []string{"event_id", "occurred_at", "title", "body", "hw_id", "type"} {
				if msg.Data[key] == "" {
					t.Errorf("data[%q] is empty", key)
				}
			}
			if _, err := time.Parse(time.RFC3339, msg.Data["occurred_at"]); err != nil {
				t.Errorf("occurred_at is not RFC3339: %v", err)
			}
			if len(msg.Data["event_id"]) != 32 {
				t.Errorf("event_id = %q, want 32 hex chars", msg.Data["event_id"])
			}
		})
	}
}

func TestWithEnvelopeDoesNotOverwriteCallerValues(t *testing.T) {
	envelope := withEnvelope(map[string]string{
		"hw_id":       "explicit-hw",
		"occurred_at": "2026-01-01T00:00:00Z",
		"title":       "Custom title",
	}, "Default title", "Default body", "param-hw")

	if envelope["hw_id"] != "explicit-hw" {
		t.Errorf("hw_id = %q, want caller value", envelope["hw_id"])
	}
	if envelope["occurred_at"] != "2026-01-01T00:00:00Z" {
		t.Errorf("occurred_at = %q, want caller value", envelope["occurred_at"])
	}
	if envelope["title"] != "Custom title" {
		t.Errorf("title = %q, want caller value", envelope["title"])
	}
}

func TestNewEventIDIsUnique(t *testing.T) {
	seen := make(map[string]bool, 1000)
	for i := 0; i < 1000; i++ {
		id := newEventID()
		if seen[id] {
			t.Fatalf("duplicate event id %q after %d draws", id, i)
		}
		seen[id] = true
	}
}

func TestTokenSuffixNeverReturnsTheWholeToken(t *testing.T) {
	if got := tokenSuffix("abc"); got != "short" {
		t.Errorf("short token suffix = %q, want the literal \"short\"", got)
	}
	if got := tokenSuffix("abcdefghijklmnop"); got != "klmnop" {
		t.Errorf("long token suffix = %q, want last 6 chars", got)
	}
}

type fakeSender struct {
	sent   []*messaging.Message
	failOn string
}

func (f *fakeSender) Send(_ context.Context, msg *messaging.Message) (string, error) {
	f.sent = append(f.sent, msg)
	if msg.Token == f.failOn {
		return "", errors.New("send failed")
	}
	return "message-id", nil
}

func TestDispatchContinuesAfterOneFailure(t *testing.T) {
	fake := &fakeSender{failOn: "dead-token"}
	svc := &NotificationService{fcm: fake}

	svc.dispatch(context.Background(), []notificationRecipient{
		{userID: "u1", token: "dead-token"},
		{userID: "u2", token: "live-token"},
	}, "hw-1", "SOS Darurat", "Budi membutuhkan bantuan",
		map[string]string{"type": "sos"}, "high")

	if len(fake.sent) != 2 {
		t.Fatalf("sent = %d messages, want 2 (a failure must not abort the rest)", len(fake.sent))
	}
	if fake.sent[1].Token != "live-token" {
		t.Errorf("second message token = %q, want live-token", fake.sent[1].Token)
	}
}

// A schedule-sync push must wake the HW app without showing anything: no
// Notification block (Android would display it), but high priority so it is
// delivered promptly while the phone dozes.
func TestBuildMessageDataIsInvisibleHighPriority(t *testing.T) {
	msg := buildMessage("tok", "hw-1", "", "",
		map[string]string{"type": "medication_schedule_changed"}, "data")

	if msg.Notification != nil {
		t.Fatal("a data push must not carry a Notification block")
	}
	if msg.Android == nil || msg.Android.Priority != "high" {
		t.Fatalf("android priority = %v, want high", msg.Android)
	}
	if msg.Data["type"] != "medication_schedule_changed" {
		t.Errorf("type = %q", msg.Data["type"])
	}
}
