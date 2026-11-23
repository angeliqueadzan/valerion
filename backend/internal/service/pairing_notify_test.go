package service

import (
	"context"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

// 5d / audit S-3 follow-up: the link/unlink notifications are fire-and-forget
// goroutines. The S-3 fix bounds them with a 10 s context. These tests prove
// the goroutine (a) actually fires and (b) runs on a context WITH a deadline,
// so a regression back to context.Background() fails here.
//
// DB-dependent (needs real rows for the ownership update and the pairing
// claim); skips without DATABASE_URL like every other integration test in
// this package.

type dispatchedCall struct {
	ctx context.Context
}

// channelDispatcher records each dispatch on a channel so the test can wait
// for the asynchronous goroutine instead of sleeping a fixed duration.
type channelDispatcher struct {
	calls chan dispatchedCall
}

func (c *channelDispatcher) SendToUsers(ctx context.Context, userIDs []string, hwID, title, body string, data map[string]string, priority string) error {
	c.calls <- dispatchedCall{ctx: ctx}
	return nil
}

// skipWithoutPairingExpiry skips when migration 015 is not applied on the
// target DB: Unlink and Link both write pairing_code_expires_at, which does
// not exist on a schema that predates that migration (same live-schema guard
// pattern as TestTriggerSOS_NullLocation).
func skipWithoutPairingExpiryColumn(t *testing.T, pool *pgxpool.Pool) {
	t.Helper()
	var exists bool
	if err := pool.QueryRow(context.Background(),
		`SELECT EXISTS (
			SELECT 1 FROM information_schema.columns
			WHERE table_name = 'heart_warrior_profiles'
			  AND column_name = 'pairing_code_expires_at'
		)`).Scan(&exists); err != nil {
		t.Fatalf("check migration 015 column: %v", err)
	}
	if !exists {
		t.Skip("migration 015_pairing_code_expiry.sql not applied on this DB — skipping")
	}
}

func TestUnlinkHeartWarrior_NotifiesWithBoundedContext(t *testing.T) {
	pool := testPool(t)
	skipWithoutPairingExpiryColumn(t, pool)
	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)

	d := &channelDispatcher{calls: make(chan dispatchedCall, 1)}
	svc := NewPairingService(pool, d)

	if err := svc.UnlinkHeartWarrior(context.Background(), guardianUserID, hwProfileID); err != nil {
		t.Fatalf("unlink: %v", err)
	}

	select {
	case call := <-d.calls:
		deadline, ok := call.ctx.Deadline()
		if !ok {
			t.Fatal("notification must run on a bounded context (S-3), got no deadline")
		}
		remaining := time.Until(deadline)
		if remaining <= 0 || remaining > 10*time.Second {
			t.Fatalf("context deadline out of the expected 0-10 s window: %v", remaining)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("unlink notification goroutine did not fire within 2 s")
	}
}

func TestLinkGuardian_NotifiesWithBoundedContext(t *testing.T) {
	pool := testPool(t)
	skipWithoutPairingExpiryColumn(t, pool)
	guardianUserID, hwUserID, hwProfileID := seedGuardianAndHW(t, pool)

	// LinkGuardian locks the guardian's guardian_profiles row; the shared
	// seed only creates the users row, so this test adds the profile.
	if _, err := pool.Exec(context.Background(),
		`INSERT INTO guardian_profiles (user_id, full_name) VALUES ($1, 'Test Guardian')`,
		guardianUserID); err != nil {
		t.Fatalf("seed guardian profile: %v", err)
	}

	// LinkGuardian claims an unused pairing code, but seedGuardianAndHW
	// already links the pair. Unlink first (draining its notification), then
	// regenerate a code and link again — the second dispatch is the one
	// under test.
	d := &channelDispatcher{calls: make(chan dispatchedCall, 2)}
	svc := NewPairingService(pool, d)

	if err := svc.UnlinkHeartWarrior(context.Background(), guardianUserID, hwProfileID); err != nil {
		t.Fatalf("unlink: %v", err)
	}
	<-d.calls // drain the unlink notification

	code, err := svc.GetOrCreateMyCode(context.Background(), hwUserID)
	if err != nil {
		t.Fatalf("generate pairing code: %v", err)
	}

	if _, err := svc.LinkGuardian(context.Background(), guardianUserID, code.Code); err != nil {
		t.Fatalf("link: %v", err)
	}

	select {
	case call := <-d.calls:
		if _, ok := call.ctx.Deadline(); !ok {
			t.Fatal("link notification must run on a bounded context (S-3)")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("link notification goroutine did not fire within 2 s")
	}
}
