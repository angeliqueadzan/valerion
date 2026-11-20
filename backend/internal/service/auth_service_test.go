package service

import (
	"context"
	"errors"
	"testing"
	"time"

	"firebase.google.com/go/v4/auth"
	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

// fakeIDTokenVerifier stands in for the Firebase Admin SDK: it maps a raw
// token string to the phone number its verified claims would carry.
type fakeIDTokenVerifier struct {
	phoneByToken map[string]string
	calls        int
}

func (f *fakeIDTokenVerifier) VerifyIDToken(_ context.Context, idToken string) (*auth.Token, error) {
	f.calls++
	phone, ok := f.phoneByToken[idToken]
	if !ok {
		return nil, errors.New("fake: token rejected")
	}
	claims := map[string]interface{}{}
	if phone != "" {
		claims["phone_number"] = phone
	}
	return &auth.Token{UID: "fake-uid", Claims: claims}, nil
}

func newRefreshTestService(pool *pgxpool.Pool, v firebaseIDTokenVerifier, expiry time.Duration) *AuthService {
	return &AuthService{
		pool:            pool,
		idTokenVerifier: v,
		jwtSecret:       []byte("test-jwt-secret-not-for-production"),
		jwtExpiry:       expiry,
		encryptionKey:   testEncryptionKey,
	}
}

func seedUserWithRole(t *testing.T, pool *pgxpool.Pool, role string) (id, phone string) {
	t.Helper()
	phone = testPhone('r')
	if err := pool.QueryRow(context.Background(),
		`INSERT INTO users (phone_number, role) VALUES ($1, $2) RETURNING id`, phone, role,
	).Scan(&id); err != nil {
		t.Fatalf("seed user: %v", err)
	}
	t.Cleanup(func() {
		pool.Exec(context.Background(), `DELETE FROM users WHERE id = $1`, id)
	})
	return id, phone
}

// The guards that need no database: they must hold even when the DB is down.
func TestRefresh_RejectsWithoutTouchingDatabase(t *testing.T) {
	ctx := context.Background()

	t.Run("dev mode (no Firebase) -> ErrRefreshUnavailable", func(t *testing.T) {
		s := newRefreshTestService(nil, nil, 8*time.Hour)
		if _, err := s.Refresh(ctx, "anything"); !errors.Is(err, ErrRefreshUnavailable) {
			t.Fatalf("got %v, want ErrRefreshUnavailable", err)
		}
	})

	t.Run("NewAuthService with nil Firebase client stays in dev mode", func(t *testing.T) {
		// Regression guard for the typed-nil trap: a nil *auth.Client stored
		// in the interface field would be != nil and bypass the dev check.
		s := NewAuthService(nil, nil, "secret", 8, testEncryptionKey)
		if _, err := s.Refresh(ctx, "anything"); !errors.Is(err, ErrRefreshUnavailable) {
			t.Fatalf("got %v, want ErrRefreshUnavailable", err)
		}
	})

	t.Run("empty token -> ErrInvalidFirebaseToken, verifier not called", func(t *testing.T) {
		v := &fakeIDTokenVerifier{}
		s := newRefreshTestService(nil, v, 8*time.Hour)
		if _, err := s.Refresh(ctx, ""); !errors.Is(err, ErrInvalidFirebaseToken) {
			t.Fatalf("got %v, want ErrInvalidFirebaseToken", err)
		}
		if v.calls != 0 {
			t.Fatalf("verifier called %d times for an empty token", v.calls)
		}
	})

	t.Run("token rejected by Firebase -> ErrInvalidFirebaseToken", func(t *testing.T) {
		s := newRefreshTestService(nil, &fakeIDTokenVerifier{}, 8*time.Hour)
		if _, err := s.Refresh(ctx, "forged"); !errors.Is(err, ErrInvalidFirebaseToken) {
			t.Fatalf("got %v, want ErrInvalidFirebaseToken", err)
		}
	})

	t.Run("verified token without phone_number -> ErrInvalidFirebaseToken", func(t *testing.T) {
		v := &fakeIDTokenVerifier{phoneByToken: map[string]string{"no-phone": ""}}
		s := newRefreshTestService(nil, v, 8*time.Hour)
		if _, err := s.Refresh(ctx, "no-phone"); !errors.Is(err, ErrInvalidFirebaseToken) {
			t.Fatalf("got %v, want ErrInvalidFirebaseToken", err)
		}
	})
}

func TestRefresh_IssuesTokenWithStoredRole(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()

	for _, role := range []string{model.RoleHeartWarrior, model.RoleGuardian} {
		t.Run(role, func(t *testing.T) {
			userID, phone := seedUserWithRole(t, pool, role)
			v := &fakeIDTokenVerifier{phoneByToken: map[string]string{"good": phone}}
			s := newRefreshTestService(pool, v, 8*time.Hour)

			before := time.Now()
			resp, err := s.Refresh(ctx, "good")
			if err != nil {
				t.Fatalf("Refresh: %v", err)
			}
			if resp.User.ID != userID || resp.User.Role != role {
				t.Fatalf("user = %s/%q, want %s/%q", resp.User.ID, resp.User.Role, userID, role)
			}

			claims, err := s.ParseToken(resp.Token)
			if err != nil {
				t.Fatalf("issued token does not parse: %v", err)
			}
			// Role comes from the database, never from the request.
			if claims.UserID != userID || claims.Role != role {
				t.Fatalf("claims = %s/%q, want %s/%q", claims.UserID, claims.Role, userID, role)
			}
			// NFR-06 unchanged: lifetime is exactly the configured 8h.
			life := claims.ExpiresAt.Time.Sub(claims.IssuedAt.Time)
			if life != 8*time.Hour {
				t.Fatalf("token lifetime = %s, want 8h", life)
			}
			if claims.IssuedAt.Time.Before(before.Add(-2 * time.Second)) {
				t.Fatalf("iat %s is older than the refresh call", claims.IssuedAt.Time)
			}
		})
	}
}

func TestRefresh_UnknownPhoneDoesNotCreateUser(t *testing.T) {
	pool := testPool(t)
	ctx := context.Background()

	phone := testPhone('x')
	v := &fakeIDTokenVerifier{phoneByToken: map[string]string{"stranger": phone}}
	s := newRefreshTestService(pool, v, 8*time.Hour)

	if _, err := s.Refresh(ctx, "stranger"); !errors.Is(err, ErrUserNotFound) {
		t.Fatalf("got %v, want ErrUserNotFound", err)
	}
	var n int
	if err := pool.QueryRow(ctx, `SELECT COUNT(*) FROM users WHERE phone_number = $1`, phone).Scan(&n); err != nil {
		t.Fatalf("count: %v", err)
	}
	if n != 0 {
		t.Fatalf("Refresh created %d user row(s); it must never create an account", n)
	}
}

// A refreshed token is an ordinary 8h session token: once its lifetime has
// passed it is rejected like any other. A negative expiry issues a token
// that is already past its exp — equivalent to moving the clock forward 8h.
func TestRefresh_IssuedTokenStillExpires(t *testing.T) {
	pool := testPool(t)
	_, phone := seedUserWithRole(t, pool, model.RoleHeartWarrior)
	v := &fakeIDTokenVerifier{phoneByToken: map[string]string{"good": phone}}
	s := newRefreshTestService(pool, v, -time.Minute)

	resp, err := s.Refresh(context.Background(), "good")
	if err != nil {
		t.Fatalf("Refresh: %v", err)
	}
	if _, err := s.ParseToken(resp.Token); err == nil {
		t.Fatal("expired refreshed token was accepted by ParseToken")
	}
}

// TestParseToken_PinsHS256 (item 7c, audit M-1): NFR-06 pins HS256. Before
// the pin, ParseToken accepted the whole HMAC family, so an HS384/HS512
// token signed with the same secret validated. Pure unit test - ParseToken
// never touches the pool or Firebase.
func TestParseToken_PinsHS256(t *testing.T) {
	svc := NewAuthService(nil, nil, "test-secret", 8, "")

	cases := []struct {
		name    string
		method  *jwt.SigningMethodHMAC
		wantErr bool
	}{
		{"HS256 is accepted", jwt.SigningMethodHS256, false},
		{"HS384 is rejected", jwt.SigningMethodHS384, true},
		{"HS512 is rejected", jwt.SigningMethodHS512, true},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			claims := &Claims{
				UserID: "user-1",
				Role:   model.RoleHeartWarrior,
				RegisteredClaims: jwt.RegisteredClaims{
					Subject:   "user-1",
					IssuedAt:  jwt.NewNumericDate(time.Now()),
					ExpiresAt: jwt.NewNumericDate(time.Now().Add(time.Hour)),
				},
			}
			token, err := jwt.NewWithClaims(tc.method, claims).SignedString([]byte("test-secret"))
			if err != nil {
				t.Fatalf("sign fixture: %v", err)
			}

			parsed, err := svc.ParseToken(token)
			if tc.wantErr && err == nil {
				t.Fatalf("expected %s to be rejected, got claims %+v", tc.method.Alg(), parsed)
			}
			if !tc.wantErr && err != nil {
				t.Fatalf("expected %s to validate, got: %v", tc.method.Alg(), err)
			}
			if !tc.wantErr && parsed.UserID != "user-1" {
				t.Fatalf("expected the claims to round-trip, got %+v", parsed)
			}
		})
	}

	// Rejects the alg=none style attack outright as well (no HMAC method).
	noneToken := jwt.NewWithClaims(jwt.SigningMethodNone, &Claims{UserID: "attacker"})
	noneSigned, err := noneToken.SignedString(jwt.UnsafeAllowNoneSignatureType)
	if err != nil {
		t.Fatalf("sign none fixture: %v", err)
	}
	if _, err := svc.ParseToken(noneSigned); err == nil {
		t.Fatal("alg=none token must be rejected")
	}
}
