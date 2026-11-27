package service

import (
	"context"
	"strings"
	"testing"
)

// ReportStatusNotice: the Heart Warrior logged out / turned location off. The
// Guardian gets ONE calm push ("info" priority, never "high"), nothing is
// written to the inbox, and a patient with no Guardian is a quiet no-op.
//
// DB-dependent (needs a linked pair); skips without DATABASE_URL.

func TestReportStatusNotice_Kinds(t *testing.T) {
	cases := []struct {
		kind      string
		wantType  string
		wantTitle string
		wantBody  string
	}{
		{"logout", "hw_logged_out", "Heart Warrior keluar", "keluar dari aplikasi"},
		{"location_off", "hw_location_off", "Lokasi dimatikan", "mematikan lokasi"},
	}
	for _, tc := range cases {
		t.Run(tc.kind, func(t *testing.T) {
			pool := testPool(t)
			_, hwUserID, hwProfileID := seedGuardianAndHW(t, pool)
			d := &fakeDispatcher{}
			svc := NewEmergencyService(pool, d, nil, nil)

			res, err := svc.ReportStatusNotice(context.Background(), hwUserID, tc.kind)
			if err != nil {
				t.Fatalf("ReportStatusNotice: %v", err)
			}
			if !res.Notified {
				t.Fatalf("a linked patient's notice must be sent, got %+v", res)
			}
			if d.calls != 1 {
				t.Fatalf("expected exactly one push, got %d", d.calls)
			}
			if d.lastPriority != "info" {
				t.Errorf("priority = %q, want info: a status notice must never be an alarm", d.lastPriority)
			}
			if d.lastTitle != tc.wantTitle {
				t.Errorf("title = %q, want %q", d.lastTitle, tc.wantTitle)
			}
			if !strings.Contains(d.lastBody, tc.wantBody) {
				t.Errorf("body = %q, want it to contain %q", d.lastBody, tc.wantBody)
			}
			if d.lastData["type"] != tc.wantType {
				t.Errorf("data type = %q, want %q", d.lastData["type"], tc.wantType)
			}
			if d.lastHW != hwProfileID {
				t.Errorf("hw id = %q, want %q", d.lastHW, hwProfileID)
			}

			// No inbox row: these are push-only.
			var inbox int
			if err := pool.QueryRow(context.Background(),
				`SELECT COUNT(*) FROM guardian_notifications WHERE hw_id = $1`, hwProfileID,
			).Scan(&inbox); err != nil {
				t.Fatalf("count inbox: %v", err)
			}
			if inbox != 0 {
				t.Errorf("a status notice must not write an inbox row, got %d", inbox)
			}
		})
	}
}

func TestReportStatusNotice_NoGuardianIsQuiet(t *testing.T) {
	pool := testPool(t)
	_, hwUserID, hwProfileID := seedGuardianAndHW(t, pool)
	if _, err := pool.Exec(context.Background(),
		`UPDATE heart_warrior_profiles SET guardian_id = NULL WHERE id = $1`, hwProfileID); err != nil {
		t.Fatalf("unlink: %v", err)
	}
	d := &fakeDispatcher{}
	svc := NewEmergencyService(pool, d, nil, nil)

	res, err := svc.ReportStatusNotice(context.Background(), hwUserID, "logout")
	if err != nil {
		t.Fatalf("ReportStatusNotice: %v", err)
	}
	if res.Notified || res.Reason != "no_guardian" {
		t.Fatalf("want no_guardian, got %+v", res)
	}
	if d.calls != 0 {
		t.Fatalf("nobody to tell, yet %d push(es) were sent", d.calls)
	}
}

func TestReportStatusNotice_RejectsUnknownKind(t *testing.T) {
	pool := testPool(t)
	_, hwUserID, _ := seedGuardianAndHW(t, pool)
	d := &fakeDispatcher{}
	svc := NewEmergencyService(pool, d, nil, nil)

	if _, err := svc.ReportStatusNotice(context.Background(), hwUserID, "reboot"); err == nil {
		t.Fatal("an unknown kind must be rejected")
	}
	if d.calls != 0 {
		t.Fatalf("a rejected kind must not push, got %d", d.calls)
	}
}
