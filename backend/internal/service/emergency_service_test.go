package service

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"

	"github.com/angelique/valerion-backend/internal/model"
)

// TestSOSRequest_CoordinateValidation is the regression test for B3/Opsi B
// (reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md): lat/lng
// must be optional (a GPS-less SOS is still accepted — rejecting it outright
// would be worse than one without a pin), but when present must be real
// coordinates, so a client bug can't silently store something that looks
// like (0,0) ever again. Pure unit test, no DB — exercises the exact
// gin binding path the handler uses.
func TestSOSRequest_CoordinateValidation(t *testing.T) {
	gin.SetMode(gin.TestMode)

	cases := []struct {
		name    string
		body    string
		wantErr bool
	}{
		{"valid coordinates", `{"latitude":-6.97,"longitude":107.63}`, false},
		{"missing coordinates — GPS-less SOS must still be accepted", `{}`, false},
		{"latitude out of range", `{"latitude":200,"longitude":107.63}`, true},
		{"longitude out of range", `{"latitude":-6.97,"longitude":-200}`, true},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			var req model.SOSRequest
			w := httptest.NewRecorder()
			c, _ := gin.CreateTestContext(w)
			c.Request = httptest.NewRequest(http.MethodPost, "/emergency/sos", strings.NewReader(tc.body))
			c.Request.Header.Set("Content-Type", "application/json")

			err := c.ShouldBindJSON(&req)
			if tc.wantErr && err == nil {
				t.Fatal("expected a validation error, got nil")
			}
			if !tc.wantErr && err != nil {
				t.Fatalf("expected no error, got: %v", err)
			}
		})
	}
}

// TestTriggerSOS_NullLocation proves the full chain (model -> service -> DB)
// honestly stores a GPS-less SOS as NULL instead of (0,0). Gated on
// migration 012_nullable_emergency_location.sql actually being applied —
// skips with a clear message otherwise, so `go test ./...` stays green
// before Izuku runs it, and starts enforcing this automatically once he does.
// TestTriggerSOS_TestFlagGated proves is_test is rejected before any DB read
// for an account that is not in TEST_SOS_USER_IDS. The pool is deliberately
// nil: a regression that moves the check after the DB lookup would panic here
// instead of silently allowing the call.
func TestTriggerSOS_TestFlagGated(t *testing.T) {
	svc := NewEmergencyService(nil, nil, nil, nil)

	_, err := svc.TriggerSOS(context.Background(), "unlisted-user", &model.SOSRequest{
		IsTest: true,
	})
	if !errors.Is(err, ErrTestSOSNotAllowed) {
		t.Fatalf("expected ErrTestSOSNotAllowed, got: %v", err)
	}
}

func TestTriggerSOS_NullLocation(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()

	var nullable string
	err := pool.QueryRow(ctx,
		`SELECT is_nullable FROM information_schema.columns
		 WHERE table_name = 'emergency_alerts' AND column_name = 'latitude'`,
	).Scan(&nullable)
	if err != nil {
		t.Fatalf("check schema: %v", err)
	}
	if nullable != "YES" {
		t.Skip("migration 012_nullable_emergency_location.sql not applied yet on this DB — skipping")
	}

	// nil *messaging.Client is the existing dev-mode path (notification_service.go
	// logs instead of sending when fcm == nil) — safe to use here.
	notification := NewNotificationService(pool, nil)
	svc := NewEmergencyService(pool, notification, NewGuardianNotificationService(pool, ""), nil)

	_, hwUserID, _ := seedGuardianAndHW(t, pool)

	alert, err := svc.TriggerSOS(ctx, hwUserID, &model.SOSRequest{
		BatteryLevel: 50,
		Source:       model.AlertTypeSOSManual,
	})
	if err != nil {
		t.Fatalf("TriggerSOS with no GPS fix should still succeed, got: %v", err)
	}
	if alert.Latitude != nil {
		t.Errorf("expected nil Latitude, got %v", *alert.Latitude)
	}
	if alert.Longitude != nil {
		t.Errorf("expected nil Longitude, got %v", *alert.Longitude)
	}
}
