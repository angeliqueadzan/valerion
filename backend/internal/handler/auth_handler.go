package handler

import (
	"context"
	"errors"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
)

// Refresh rate limit (K-07): a healthy client refreshes about once per JWT
// lifetime (8h), so 10 per minute per user only ever stops a loop or abuse.
const (
	refreshLimitPerWindow = 10
	refreshLimitWindow    = time.Minute
)

// authServiceAPI is the slice of AuthService this handler uses, declared here
// (AGENTS.md §3.2: interfaces belong to the consumer). It exists so the status
// mapping below — 401/404/429/501 decide whether an elderly patient is logged
// out and FallGuard stops — is covered by tests without a database.
type authServiceAPI interface {
	Refresh(ctx context.Context, firebaseIDToken string) (*model.AuthResponse, error)
	RegisterOrLogin(ctx context.Context, req *model.RegisterOrLoginRequest) (*model.AuthResponse, error)
	SelectRole(ctx context.Context, userID, role string) (*model.AuthResponse, error)
	GetByID(ctx context.Context, userID string) (*model.User, error)
}

type AuthHandler struct {
	authService    authServiceAPI
	refreshLimiter *fixedWindowLimiter
}

func NewAuthHandler(authService *service.AuthService) *AuthHandler {
	return &AuthHandler{
		authService:    authService,
		refreshLimiter: newFixedWindowLimiter(refreshLimitPerWindow, refreshLimitWindow),
	}
}

// Refresh backs POST /api/v1/auth/refresh. Deliberately NOT behind the JWT
// middleware: its whole purpose is to replace a session JWT that has already
// expired. Authentication is the Firebase ID token in the body, verified by
// the service. The body carries nothing else — in particular no phone number
// and no role.
//
// Status mapping (the client treats 401/404/501 as "log out", everything else as
// "try again later"):
//
//	401 invalid/expired Firebase ID token
//	404 verified, but no Valerion account for that phone number
//	429 too many refreshes for this user
//	501 backend has no Firebase credentials (dev bypass): refresh does not
//	    exist in this deployment. Not 503, which a proxy or a real outage
//	    also produces and which the client must treat as transient.
func (h *AuthHandler) Refresh(c *gin.Context) {
	var req model.RefreshRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	resp, err := h.authService.Refresh(c.Request.Context(), req.FirebaseIDToken)
	switch {
	case errors.Is(err, service.ErrInvalidFirebaseToken):
		// Generic message: do not echo Firebase's verification detail.
		c.JSON(http.StatusUnauthorized, gin.H{"error": service.ErrInvalidFirebaseToken.Error()})
		return
	case errors.Is(err, service.ErrUserNotFound):
		c.JSON(http.StatusNotFound, gin.H{"error": err.Error()})
		return
	case errors.Is(err, service.ErrRefreshUnavailable):
		c.JSON(http.StatusNotImplemented, gin.H{"error": err.Error()})
		return
	case err != nil:
		c.JSON(http.StatusInternalServerError, gin.H{"error": "refresh gagal"})
		return
	}

	// Keyed by the VERIFIED user, after verification: an unauthenticated
	// caller cannot burn someone else's quota, and a bad token is rejected
	// above without touching the limiter.
	if !h.refreshLimiter.allow(resp.User.ID) {
		c.JSON(http.StatusTooManyRequests, gin.H{"error": "terlalu banyak permintaan refresh, coba lagi sebentar"})
		return
	}
	c.JSON(http.StatusOK, resp)
}

// RegisterOrLogin backs POST /api/v1/auth/register — the single entry point
// after Firebase phone auth on the client.
func (h *AuthHandler) RegisterOrLogin(c *gin.Context) {
	var req model.RegisterOrLoginRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	resp, err := h.authService.RegisterOrLogin(c.Request.Context(), &req)
	if err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, resp)
}

func (h *AuthHandler) SelectRole(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.SelectRoleRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	resp, err := h.authService.SelectRole(c.Request.Context(), userID.(string), req.Role)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, resp)
}

// GetProfile backs GET /api/v1/auth/me — returns the current user record.
func (h *AuthHandler) GetProfile(c *gin.Context) {
	userID, _ := c.Get("user_id")

	user, err := h.authService.GetByID(c.Request.Context(), userID.(string))
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, user)
}
