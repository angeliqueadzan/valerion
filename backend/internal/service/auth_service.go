package service

import (
	"context"
	"errors"
	"fmt"
	"time"

	"firebase.google.com/go/v4/auth"
	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

// Claims is the payload of the backend-issued session JWT.
type Claims struct {
	UserID string `json:"user_id"`
	Role   string `json:"role"`
	jwt.RegisteredClaims
}

// firebaseIDTokenVerifier is the one Firebase Admin capability Refresh needs.
// Declared here, at the consumer, so tests can substitute a fake without a
// Firebase project. *auth.Client satisfies it.
type firebaseIDTokenVerifier interface {
	VerifyIDToken(ctx context.Context, idToken string) (*auth.Token, error)
}

// Sentinel errors for Refresh; the handler maps them to HTTP statuses.
var (
	// ErrRefreshUnavailable: the backend runs without Firebase credentials
	// (AUTH_DEV_BYPASS), so there is nothing to verify a refresh against.
	ErrRefreshUnavailable = errors.New("refresh tidak tersedia dalam mode dev")
	// ErrInvalidFirebaseToken: the Firebase ID token is missing, expired,
	// revoked, malformed, or carries no phone number.
	ErrInvalidFirebaseToken = errors.New("firebase id token tidak valid")
	// ErrUserNotFound: the verified phone number has no Valerion account.
	// Refresh never creates one — the client must do a normal login.
	ErrUserNotFound = errors.New("user tidak ditemukan")
)

type AuthService struct {
	pool         *pgxpool.Pool
	firebaseAuth *auth.Client // nil in dev mode
	// idTokenVerifier is firebaseAuth seen through the narrow interface, and
	// stays a nil INTERFACE in dev mode. It must not be assigned a nil
	// *auth.Client directly: a nil pointer inside an interface is != nil and
	// would make dev mode look like Firebase is configured.
	idTokenVerifier firebaseIDTokenVerifier
	jwtSecret       []byte
	jwtExpiry       time.Duration
	encryptionKey   string
}

func NewAuthService(pool *pgxpool.Pool, firebaseAuth *auth.Client, jwtSecret string, jwtExpiryHours int, encryptionKey string) *AuthService {
	s := &AuthService{
		pool:          pool,
		firebaseAuth:  firebaseAuth,
		jwtSecret:     []byte(jwtSecret),
		jwtExpiry:     time.Duration(jwtExpiryHours) * time.Hour,
		encryptionKey: encryptionKey,
	}
	if firebaseAuth != nil {
		s.idTokenVerifier = firebaseAuth
	}
	return s
}

// Refresh exchanges a still-valid Firebase ID token for a new Valerion session
// JWT carrying the role stored in the database. The client calls it on a 401
// so an elderly patient's session — and with it FallGuard — does not end
// every 8 hours (decision D6, FR-26). NFR-06 is unchanged: the issued token
// has the same lifetime and shape as one from RegisterOrLogin.
//
// It grants nothing RegisterOrLogin does not already grant for the same
// Firebase ID token, and strictly less: it never creates a user and never
// writes. Identity comes only from the VERIFIED token's phone_number claim —
// nothing from the request body is trusted — and the role is read from the
// database, so a refresh cannot change or escalate it.
func (s *AuthService) Refresh(ctx context.Context, firebaseIDToken string) (*model.AuthResponse, error) {
	if s.idTokenVerifier == nil {
		return nil, ErrRefreshUnavailable
	}
	if firebaseIDToken == "" {
		return nil, ErrInvalidFirebaseToken
	}
	tok, err := s.idTokenVerifier.VerifyIDToken(ctx, firebaseIDToken)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrInvalidFirebaseToken, err)
	}
	phone, _ := tok.Claims["phone_number"].(string)
	if phone == "" {
		return nil, fmt.Errorf("%w: tanpa nomor telepon", ErrInvalidFirebaseToken)
	}

	var u model.User
	err = s.pool.QueryRow(ctx, `
		SELECT id, phone_number, COALESCE(firebase_uid, ''), COALESCE(role, ''), COALESCE(fcm_token, ''), created_at
		FROM users WHERE phone_number = $1`, phone,
	).Scan(&u.ID, &u.PhoneNumber, &u.FirebaseUID, &u.Role, &u.FCMToken, &u.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrUserNotFound
	}
	if err != nil {
		return nil, fmt.Errorf("refresh: load user: %w", err)
	}

	token, err := s.issueToken(&u)
	if err != nil {
		return nil, err
	}
	return &model.AuthResponse{Token: token, User: u}, nil
}

// RegisterOrLogin verifies the caller's Firebase identity, upserts the users
// row keyed by phone number, and returns a backend session JWT.
//
// When the Firebase Admin SDK is not configured (s.firebaseAuth == nil), the
// client-supplied phone_number / firebase_uid are trusted without
// verification. main.go refuses to boot into this state unless
// AUTH_DEV_BYPASS=true was explicitly set, so reaching this branch means dev
// bypass was a deliberate choice, not a missing env var in production.
func (s *AuthService) RegisterOrLogin(ctx context.Context, req *model.RegisterOrLoginRequest) (*model.AuthResponse, error) {
	phone := req.PhoneNumber
	firebaseUID := req.FirebaseUID

	if s.firebaseAuth != nil {
		if req.FirebaseIDToken == "" {
			return nil, errors.New("firebase_id_token is required")
		}
		tok, err := s.firebaseAuth.VerifyIDToken(ctx, req.FirebaseIDToken)
		if err != nil {
			return nil, fmt.Errorf("verify firebase id token: %w", err)
		}
		firebaseUID = tok.UID
		if p, ok := tok.Claims["phone_number"].(string); ok && p != "" {
			phone = p
		}
	}

	if phone == "" {
		return nil, errors.New("phone number could not be determined")
	}

	var u model.User
	err := s.pool.QueryRow(ctx, `
		INSERT INTO users (phone_number, firebase_uid)
		VALUES ($1, $2)
		ON CONFLICT (phone_number)
		DO UPDATE SET firebase_uid = COALESCE(EXCLUDED.firebase_uid, users.firebase_uid)
		RETURNING id, phone_number, COALESCE(firebase_uid, ''), COALESCE(role, ''), COALESCE(fcm_token, ''), created_at`,
		phone, nullIfEmpty(firebaseUID),
	).Scan(&u.ID, &u.PhoneNumber, &u.FirebaseUID, &u.Role, &u.FCMToken, &u.CreatedAt)
	if err != nil {
		return nil, fmt.Errorf("upsert user: %w", err)
	}

	token, err := s.issueToken(&u)
	if err != nil {
		return nil, err
	}
	return &model.AuthResponse{Token: token, User: u}, nil
}

// SelectRole sets the account role and re-issues the session JWT so the new
// role is reflected in the token claims the middleware reads.
//
// It also ensures the role's profile row exists (placeholder name = phone
// number, overwritten by the real name forms later). Without this, a fresh
// HW can never reach GET /pairing/my-code and a fresh Guardian can never
// POST /pairing/link — both fail on the missing row, deadlocking onboarding
// for whichever side opens the app first.
func (s *AuthService) SelectRole(ctx context.Context, userID, role string) (*model.AuthResponse, error) {
	var u model.User
	err := s.pool.QueryRow(ctx, `
		UPDATE users SET role = $1 WHERE id = $2
		RETURNING id, phone_number, COALESCE(firebase_uid, ''), COALESCE(role, ''), COALESCE(fcm_token, ''), created_at`,
		role, userID,
	).Scan(&u.ID, &u.PhoneNumber, &u.FirebaseUID, &u.Role, &u.FCMToken, &u.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, errors.New("user not found")
	}
	if err != nil {
		return nil, fmt.Errorf("update role: %w", err)
	}

	switch role {
	case model.RoleHeartWarrior:
		// comorbidities/allergies are NOT NULL with no DB-level default
		// since migration 014 (NFR-05) — a DEFAULT expression can't call
		// current_setting('valerion.encryption_key'), that GUC only exists
		// in the one-off migration session, never in the app's normal
		// connections. Insert an explicit encrypted empty array instead,
		// same reasoning as ProfileService.CreateHeartWarriorProfile.
		if _, err := s.pool.Exec(ctx, `
			INSERT INTO heart_warrior_profiles (user_id, full_name, comorbidities, allergies)
			VALUES ($1, $2, pgp_sym_encrypt('[]', $3), pgp_sym_encrypt('[]', $3))
			ON CONFLICT (user_id) DO NOTHING`, u.ID, u.PhoneNumber, s.encryptionKey); err != nil {
			return nil, fmt.Errorf("ensure heart warrior profile: %w", err)
		}
	case model.RoleGuardian:
		if _, err := s.pool.Exec(ctx, `
			INSERT INTO guardian_profiles (user_id, full_name)
			VALUES ($1, $2)
			ON CONFLICT (user_id) DO NOTHING`, u.ID, u.PhoneNumber); err != nil {
			return nil, fmt.Errorf("ensure guardian profile: %w", err)
		}
	}

	token, err := s.issueToken(&u)
	if err != nil {
		return nil, err
	}
	return &model.AuthResponse{Token: token, User: u}, nil
}

func (s *AuthService) GetByID(ctx context.Context, userID string) (*model.User, error) {
	var u model.User
	err := s.pool.QueryRow(ctx, `
		SELECT id, phone_number, COALESCE(firebase_uid, ''), COALESCE(role, ''), COALESCE(fcm_token, ''), created_at
		FROM users WHERE id = $1`, userID,
	).Scan(&u.ID, &u.PhoneNumber, &u.FirebaseUID, &u.Role, &u.FCMToken, &u.CreatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, errors.New("user not found")
	}
	if err != nil {
		return nil, fmt.Errorf("get user: %w", err)
	}
	return &u, nil
}

func (s *AuthService) issueToken(u *model.User) (string, error) {
	now := time.Now()
	claims := &Claims{
		UserID: u.ID,
		Role:   u.Role,
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   u.ID,
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(now.Add(s.jwtExpiry)),
		},
	}
	signed, err := jwt.NewWithClaims(jwt.SigningMethodHS256, claims).SignedString(s.jwtSecret)
	if err != nil {
		return "", fmt.Errorf("sign jwt: %w", err)
	}
	return signed, nil
}

// ParseToken validates a session JWT and returns its claims. Used by the auth
// middleware.
func (s *AuthService) ParseToken(tokenStr string) (*Claims, error) {
	claims := &Claims{}
	_, err := jwt.ParseWithClaims(tokenStr, claims, func(t *jwt.Token) (interface{}, error) {
		// Pinned to exactly HS256, not the whole HMAC family (NFR-06 pins
		// HS256; audit M-1). HS384/HS512 tokens signed with the same secret
		// are rejected here instead of accepted.
		if t.Method != jwt.SigningMethodHS256 {
			return nil, fmt.Errorf("unexpected signing method: %v", t.Header["alg"])
		}
		return s.jwtSecret, nil
	})
	if err != nil {
		return nil, err
	}
	if claims.UserID == "" {
		return nil, errors.New("token missing user_id")
	}
	return claims, nil
}
