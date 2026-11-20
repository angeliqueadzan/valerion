package handler

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
)

// fakeAuthService lets the tests drive every branch of the refresh status
// mapping without a database or Firebase. Only Refresh carries behaviour; the
// other methods exist to satisfy authServiceAPI.
type fakeAuthService struct {
	refreshResp *model.AuthResponse
	refreshErr  error
}

func (f *fakeAuthService) Refresh(_ context.Context, _ string) (*model.AuthResponse, error) {
	return f.refreshResp, f.refreshErr
}

func (f *fakeAuthService) RegisterOrLogin(_ context.Context, _ *model.RegisterOrLoginRequest) (*model.AuthResponse, error) {
	return nil, errors.New("not used")
}

func (f *fakeAuthService) SelectRole(_ context.Context, _, _ string) (*model.AuthResponse, error) {
	return nil, errors.New("not used")
}

func (f *fakeAuthService) GetByID(_ context.Context, _ string) (*model.User, error) {
	return nil, errors.New("not used")
}

func newTestAuthHandler(svc authServiceAPI) *AuthHandler {
	h := &AuthHandler{authService: svc, refreshLimiter: newFixedWindowLimiter(refreshLimitPerWindow, refreshLimitWindow)}
	return h
}

func runRefresh(h *AuthHandler, body string) *httptest.ResponseRecorder {
	gin.SetMode(gin.TestMode)
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	req := httptest.NewRequest(http.MethodPost, "/api/v1/auth/refresh", strings.NewReader(body))
	req.Header.Set("Content-Type", "application/json")
	c.Request = req
	h.Refresh(c)
	return w
}

func okRefresh(userID string) *model.AuthResponse {
	return &model.AuthResponse{Token: "jwt", User: model.User{ID: userID}}
}

// The client decides "log out" vs "try again later" purely from the status
// code (see api_service.dart::_runRefresh). Each code below is therefore a
// safety decision, not an HTTP detail: 401/404/501 stop FallGuard, 429 and 5xx
// must not.
func TestRefresh_StatusMapping(t *testing.T) {
	tests := []struct {
		name string
		err  error
		want int
	}{
		{"invalid firebase token -> 401", service.ErrInvalidFirebaseToken, http.StatusUnauthorized},
		{"wrapped invalid token -> 401", fmt.Errorf("%w: expired", service.ErrInvalidFirebaseToken), http.StatusUnauthorized},
		{"verified but no account -> 404", service.ErrUserNotFound, http.StatusNotFound},
		{"dev mode without credentials -> 501", service.ErrRefreshUnavailable, http.StatusNotImplemented},
		{"unexpected failure -> 500", errors.New("boom"), http.StatusInternalServerError},
		{"success -> 200", nil, http.StatusOK},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			h := newTestAuthHandler(&fakeAuthService{refreshResp: okRefresh("user-1"), refreshErr: tc.err})
			w := runRefresh(h, `{"firebase_id_token":"firebase-token"}`)

			if w.Code != tc.want {
				t.Fatalf("status = %d, want %d (body: %s)", w.Code, tc.want, w.Body.String())
			}
		})
	}
}

// A 401 must not leak Firebase's verification detail to the client.
func TestRefresh_InvalidTokenMessageIsGeneric(t *testing.T) {
	h := newTestAuthHandler(&fakeAuthService{
		refreshErr: fmt.Errorf("%w: certificate for project x expired", service.ErrInvalidFirebaseToken),
	})
	w := runRefresh(h, `{"firebase_id_token":"firebase-token"}`)

	var body map[string]string
	if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode body: %v", err)
	}
	if body["error"] != service.ErrInvalidFirebaseToken.Error() {
		t.Fatalf("error = %q, want the generic message %q", body["error"], service.ErrInvalidFirebaseToken.Error())
	}
}

func TestRefresh_MissingTokenIsBadRequest(t *testing.T) {
	h := newTestAuthHandler(&fakeAuthService{refreshResp: okRefresh("user-1")})
	w := runRefresh(h, `{}`)

	if w.Code != http.StatusBadRequest {
		t.Fatalf("status = %d, want 400", w.Code)
	}
}

// A verified user refreshing in a tight loop gets 429, which the client treats
// as transient: it must NOT log the patient out.
func TestRefresh_RateLimitsVerifiedUser(t *testing.T) {
	h := newTestAuthHandler(&fakeAuthService{refreshResp: okRefresh("user-1")})

	for i := 0; i < refreshLimitPerWindow; i++ {
		if w := runRefresh(h, `{"firebase_id_token":"firebase-token"}`); w.Code != http.StatusOK {
			t.Fatalf("request %d: status = %d, want 200", i+1, w.Code)
		}
	}
	if w := runRefresh(h, `{"firebase_id_token":"firebase-token"}`); w.Code != http.StatusTooManyRequests {
		t.Fatalf("request %d: status = %d, want 429", refreshLimitPerWindow+1, w.Code)
	}

	// Another user is unaffected: the limiter is keyed by the verified user.
	h.authService = &fakeAuthService{refreshResp: okRefresh("user-2")}
	if w := runRefresh(h, `{"firebase_id_token":"firebase-token"}`); w.Code != http.StatusOK {
		t.Fatalf("different user: status = %d, want 200", w.Code)
	}
}

// Rejected tokens are refused before the limiter, so an attacker cannot burn a
// legitimate user's quota with invalid tokens.
func TestRefresh_BadTokenDoesNotConsumeQuota(t *testing.T) {
	h := newTestAuthHandler(&fakeAuthService{refreshErr: service.ErrInvalidFirebaseToken})
	for i := 0; i < refreshLimitPerWindow+5; i++ {
		if w := runRefresh(h, `{"firebase_id_token":"bad"}`); w.Code != http.StatusUnauthorized {
			t.Fatalf("bad token %d: status = %d, want 401", i+1, w.Code)
		}
	}

	h.authService = &fakeAuthService{refreshResp: okRefresh("user-1")}
	if w := runRefresh(h, `{"firebase_id_token":"good"}`); w.Code != http.StatusOK {
		t.Fatalf("valid token after bad-token burst: status = %d, want 200", w.Code)
	}
}
