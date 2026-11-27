package service

import (
	"bytes"
	"context"
	"errors"
	"log"
	"strings"
	"testing"
)

// 5c / audit S-2: the four alert call sites (SOS, Yellow Alert,
// monitoring-stopped, voice BANTUAN) used to discard the dispatch error with
// `_ =`. The helper must keep the fail-open contract — a dispatch failure
// never breaks the alert — but it must also LOG the failure, because the
// only part of SendToUsers that can return an error is the recipient-lookup
// phase, and an SOS push lost there previously vanished without a trace.

type fakeDispatcher struct {
	err          error
	calls        int
	lastHW       string
	lastTitle    string
	lastBody     string
	lastPriority string
	lastData     map[string]string
}

func (f *fakeDispatcher) SendToUsers(ctx context.Context, userIDs []string, hwID, title, body string, data map[string]string, priority string) error {
	f.calls++
	f.lastHW = hwID
	f.lastTitle = title
	f.lastBody = body
	f.lastPriority = priority
	f.lastData = data
	return f.err
}

func captureStdLog(t *testing.T, fn func()) string {
	t.Helper()
	var buf bytes.Buffer
	prev := log.Writer()
	log.SetOutput(&buf)
	defer log.SetOutput(prev)
	fn()
	return buf.String()
}

func TestNotifyGuardiansBestEffort_DispatchErrorIsLoggedNotReturned(t *testing.T) {
	d := &fakeDispatcher{err: errors.New("db lookup down")}

	var returned error
	out := captureStdLog(t, func() {
		// The helper's contract is "never returns an error": fail-open.
		func() {
			defer func() {
				if r := recover(); r != nil {
					t.Fatalf("helper panicked on a dispatcher error: %v", r)
				}
			}()
			notifyGuardiansBestEffort(context.Background(), d,
				[]string{"guardian-1"}, "hw-1",
				"SOS Darurat", "Pasien membutuhkan bantuan.",
				map[string]string{"type": "sos"}, "high", "sos")
		}()
	})

	if d.calls != 1 {
		t.Fatalf("dispatcher must be called exactly once, got %d", d.calls)
	}
	if returned != nil {
		t.Fatalf("helper must not return an error, got: %v", returned)
	}
	if !strings.Contains(out, "FCM dispatch failed (sos)") {
		t.Fatalf("dispatch failure must be logged with its category, log = %q", out)
	}
	if strings.Contains(out, "guardian-1") || strings.Contains(out, "Pasien membutuhkan bantuan") {
		t.Fatalf("the log line must not leak recipient ids or alert text: %q", out)
	}
}

func TestNotifyGuardiansBestEffort_SuccessIsSilent(t *testing.T) {
	d := &fakeDispatcher{err: nil}

	out := captureStdLog(t, func() {
		notifyGuardiansBestEffort(context.Background(), d,
			[]string{"guardian-1"}, "hw-1",
			"SOS Darurat", "body", map[string]string{"type": "sos"}, "high", "sos")
	})

	if d.calls != 1 {
		t.Fatalf("dispatcher must be called exactly once, got %d", d.calls)
	}
	if out != "" {
		t.Fatalf("a successful dispatch must not log, log = %q", out)
	}
}

// Compile-time proof the production dispatcher satisfies the consumer-side
// interface (the constructors now take alertDispatcher).
var _ alertDispatcher = (*NotificationService)(nil)
