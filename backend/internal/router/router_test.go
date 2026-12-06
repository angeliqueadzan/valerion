package router

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/golang-jwt/jwt/v5"

	"github.com/angelique/valerion-backend/internal/service"
)

// TestClientRoutesAreRegistered guards against the "handler exists but the
// route was never registered" defect: the saved-locations feature shipped
// with handler + service + Flutter screen, yet every call 404'd because
// router.Setup never mounted it. Each entry below is an endpoint a client
// (Flutter app or native Android service) actually calls.
//
// Services are nil on purpose: Setup only wires handlers, nothing is invoked.
func TestClientRoutesAreRegistered(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := Setup(nil, nil, nil, nil, nil, nil, nil, nil, nil, nil)

	registered := map[string]bool{}
	for _, ri := range r.Routes() {
		registered[ri.Method+" "+ri.Path] = true
	}

	want := []string{
		"POST /api/v1/auth/register",
		"POST /api/v1/auth/refresh",
		"POST /api/v1/auth/role",
		"GET /api/v1/auth/me",
		"PUT /api/v1/heart-warrior/profile",
		"GET /api/v1/heart-warrior/profile",
		"GET /api/v1/pairing/status",
		"GET /api/v1/pairing/my-code",
		"POST /api/v1/pairing/link",
		"GET /api/v1/guardian/heart-warriors",
		"GET /api/v1/medications",
		"GET /api/v1/medications/today",
		"POST /api/v1/medications",
		"PUT /api/v1/medications/:id",
		"DELETE /api/v1/medications/:id",
		"POST /api/v1/medications/:id/adherence",
		"GET /api/v1/medications/:id/adherence-instruction",
		"POST /api/v1/emergency/sos",
		"POST /api/v1/emergency/yellow-alert",
		"GET /api/v1/emergency/alerts",
		"PUT /api/v1/emergency/alerts/:id/status",
		"POST /api/v1/emergency/fall-cancelled",
		"POST /api/v1/emergency/monitoring-stopped",
		"POST /api/v1/emergency/status-notice",
		"POST /api/v1/emergency/fcm-token",
		"POST /api/v1/voice/process",
		"GET /api/v1/guardian/activity-log",
		"GET /api/v1/guardian/notifications",
		"PATCH /api/v1/guardian/notifications/:id/read",
		"PATCH /api/v1/guardian/notifications/read-all",
		"GET /api/v1/guardian/heart-warrior-location",
		"GET /api/v1/guardian/reverse-geocode",
		"GET /api/v1/guardian/saved-locations",
		"POST /api/v1/guardian/saved-locations",
		"DELETE /api/v1/guardian/saved-locations/:id",
		// Native FallGuardService posts here, outside /api/v1.
		"PATCH /heart-warrior/location",
		"PATCH /heart-warrior/battery",
	}
	for _, route := range want {
		if !registered[route] {
			t.Errorf("route not registered: %s", route)
		}
	}
}

// TestMonitoringStopped_HeartWarriorOnly covers K-01 §4: the monitor-service
// endpoint is reachable only with a heart_warrior token. A Guardian (or no
// token) is stopped by the middleware before any handler or database code
// runs — which is why nil services are safe here.
func TestMonitoringStopped_HeartWarriorOnly(t *testing.T) {
	gin.SetMode(gin.TestMode)
	const secret = "router-test-secret"
	authService := service.NewAuthService(nil, nil, secret, 8, "unused")
	r := Setup(authService, nil, nil, nil, nil, nil, nil, nil, nil, nil)

	token := func(role string) string {
		claims := &service.Claims{
			UserID: "user-1",
			Role:   role,
			RegisteredClaims: jwt.RegisteredClaims{
				ExpiresAt: jwt.NewNumericDate(time.Now().Add(time.Hour)),
			},
		}
		signed, err := jwt.NewWithClaims(jwt.SigningMethodHS256, claims).SignedString([]byte(secret))
		if err != nil {
			t.Fatalf("sign: %v", err)
		}
		return signed
	}
	call := func(bearer string) int {
		req := httptest.NewRequest(http.MethodPost, "/api/v1/emergency/monitoring-stopped", nil)
		if bearer != "" {
			req.Header.Set("Authorization", "Bearer "+bearer)
		}
		rec := httptest.NewRecorder()
		r.ServeHTTP(rec, req)
		return rec.Code
	}

	if got := call(""); got != http.StatusUnauthorized {
		t.Errorf("no token: status %d, want 401", got)
	}
	if got := call(token("guardian")); got != http.StatusForbidden {
		t.Errorf("guardian token: status %d, want 403", got)
	}
	if got := call(token("")); got != http.StatusForbidden {
		t.Errorf("token without a role: status %d, want 403", got)
	}
}
