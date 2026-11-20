package service

import (
	"context"
	"testing"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/jackc/pgx/v5/pgxpool"
)

// 5e / audit S-4: the client generates client_event_id once per logical alert
// and reuses it across retries. The partial unique index
// (heart_warrior_id, client_event_id) absorbs the conflicting insert, and the
// notified_at rescue rule decides whether the Guardian is notified again:
//   - duplicate + notified_at SET  -> suppress FCM + inbox entirely
//   - duplicate + notified_at NULL -> RE-dispatch (safety bias: the first
//     delivery never completed), then stamp notified_at
// One patient's id can never read or swallow another patient's alert — the
// index and the read-back are both scoped by heart_warrior_id.
//
// DB-dependent; skips without DATABASE_URL and skips again when migration 019
// has not been applied yet (the dedupe columns do not exist).

// skipWithoutEmergencyDedupeColumns skips when migration 019 is not applied:
// client_event_id / notified_at do not exist on a schema that predates it
// (same live-schema guard pattern as TestTriggerSOS_NullLocation).
func skipWithoutEmergencyDedupeColumns(t *testing.T, pool *pgxpool.Pool) {
	t.Helper()
	var count int
	if err := pool.QueryRow(context.Background(), `
		SELECT COUNT(*) FROM information_schema.columns
		WHERE table_name = 'emergency_alerts'
		  AND column_name IN ('client_event_id', 'notified_at')`,
	).Scan(&count); err != nil {
		t.Fatalf("check migration 019 columns: %v", err)
	}
	if count < 2 {
		t.Skip("migration 019_sos_client_event_id.sql not applied on this DB — skipping")
	}
}

func TestTriggerSOS_Dedupe(t *testing.T) {
	pool := testPool(t)
	skipWithoutEmergencyDedupeColumns(t, pool)
	guardianUserID, _, _ := seedGuardianAndHW(t, pool)

	d := &fakeDispatcher{}
	svc := NewEmergencyService(pool, d, nil, nil)
	ctx := context.Background()

	req := &model.SOSRequest{ClientEventID: "evt-same-1", BatteryLevel: 50}
	first, err := svc.TriggerSOS(ctx, guardianUserID, req)
	if err != nil {
		t.Fatalf("first send: %v", err)
	}
	if first.Duplicate {
		t.Fatal("first send must not be flagged duplicate")
	}

	second, err := svc.TriggerSOS(ctx, guardianUserID, req)
	if err != nil {
		t.Fatalf("retry with the same id: %v", err)
	}
	if !second.Duplicate {
		t.Fatal("the retry must be flagged duplicate")
	}
	if second.ID != first.ID {
		t.Fatalf("duplicate must resolve to the SAME patient's row: got %s, want %s", second.ID, first.ID)
	}

	// One row for the id, dispatched exactly once (the rescue path only fires
	// when notified_at was NULL, and the first dispatch stamped it).
	var rows int
	if err := pool.QueryRow(ctx,
		`SELECT COUNT(*) FROM emergency_alerts WHERE client_event_id = $1`,
		"evt-same-1").Scan(&rows); err != nil {
		t.Fatalf("count rows: %v", err)
	}
	if rows != 1 {
		t.Fatalf("expected exactly 1 alert row for the reused id, got %d", rows)
	}
	if d.calls != 1 {
		t.Fatalf("expected exactly 1 dispatch, got %d", d.calls)
	}

	// notified_at stamped by the successful first dispatch.
	var notified bool
	if err := pool.QueryRow(ctx,
		`SELECT notified_at IS NOT NULL FROM emergency_alerts WHERE id = $1`,
		first.ID).Scan(&notified); err != nil {
		t.Fatalf("check notified_at: %v", err)
	}
	if !notified {
		t.Fatal("notified_at must be stamped after a completed dispatch")
	}
}

func TestTriggerSOS_DuplicateWithNullNotifiedAtRescues(t *testing.T) {
	pool := testPool(t)
	skipWithoutEmergencyDedupeColumns(t, pool)
	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)

	// Simulate the crash window: the row exists but the dispatch phase never
	// completed (notified_at NULL).
	if _, err := pool.Exec(context.Background(), `
		INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, status, client_event_id)
		VALUES ($1, 'sos_manual', 'red', 'active', 'evt-rescue-1')`,
		hwProfileID); err != nil {
		t.Fatalf("seed un-notified row: %v", err)
	}

	d := &fakeDispatcher{}
	svc := NewEmergencyService(pool, d, nil, nil)

	res, err := svc.TriggerSOS(context.Background(), guardianUserID,
		&model.SOSRequest{ClientEventID: "evt-rescue-1"})
	if err != nil {
		t.Fatalf("rescue send: %v", err)
	}
	if !res.Duplicate {
		t.Fatal("must be flagged duplicate")
	}
	if d.calls != 1 {
		t.Fatalf("safety bias: a notified_at-NULL duplicate MUST re-dispatch, got %d dispatches", d.calls)
	}

	var notified bool
	if err := pool.QueryRow(context.Background(),
		`SELECT notified_at IS NOT NULL FROM emergency_alerts WHERE client_event_id = 'evt-rescue-1'`,
	).Scan(&notified); err != nil {
		t.Fatalf("check notified_at: %v", err)
	}
	if !notified {
		t.Fatal("the rescue must stamp notified_at")
	}
}

func TestTriggerSOS_DuplicateWithNotifiedAtSuppressed(t *testing.T) {
	pool := testPool(t)
	skipWithoutEmergencyDedupeColumns(t, pool)
	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)

	// Completed first delivery: row + notified_at set.
	if _, err := pool.Exec(context.Background(), `
		INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, status, client_event_id, notified_at)
		VALUES ($1, 'sos_manual', 'red', 'active', 'evt-done-1', NOW())`,
		hwProfileID); err != nil {
		t.Fatalf("seed notified row: %v", err)
	}

	d := &fakeDispatcher{}
	svc := NewEmergencyService(pool, d, nil, nil)

	res, err := svc.TriggerSOS(context.Background(), guardianUserID,
		&model.SOSRequest{ClientEventID: "evt-done-1"})
	if err != nil {
		t.Fatalf("duplicate send: %v", err)
	}
	if !res.Duplicate {
		t.Fatal("must be flagged duplicate")
	}
	if d.calls != 0 {
		t.Fatalf("a notified duplicate must be fully suppressed, got %d dispatches", d.calls)
	}
}

func TestTriggerSOS_SameIdDifferentPatientsDoNotSwallow(t *testing.T) {
	pool := testPool(t)
	skipWithoutEmergencyDedupeColumns(t, pool)
	// Two independent pairs: the same client_event_id must create TWO rows
	// and dispatch TWICE — one patient's id can never swallow another's.
	g1, _, hw1 := seedGuardianAndHW(t, pool)
	g2, _, hw2 := seedGuardianAndHW(t, pool)

	d := &fakeDispatcher{}
	svc := NewEmergencyService(pool, d, nil, nil)
	ctx := context.Background()

	r1, err := svc.TriggerSOS(ctx, g1, &model.SOSRequest{ClientEventID: "evt-shared"})
	if err != nil {
		t.Fatalf("patient 1 send: %v", err)
	}
	r2, err := svc.TriggerSOS(ctx, g2, &model.SOSRequest{ClientEventID: "evt-shared"})
	if err != nil {
		t.Fatalf("patient 2 send: %v", err)
	}
	if r1.Duplicate || r2.Duplicate {
		t.Fatal("different patients sharing an id are NOT duplicates of each other")
	}
	if r1.ID == r2.ID {
		t.Fatal("the two patients must get distinct alert rows")
	}

	var rows int
	if err := pool.QueryRow(ctx,
		`SELECT COUNT(*) FROM emergency_alerts WHERE client_event_id = 'evt-shared'`).Scan(&rows); err != nil {
		t.Fatalf("count rows: %v", err)
	}
	if rows != 2 {
		t.Fatalf("expected 2 rows (one per patient) for the shared id, got %d", rows)
	}
	if d.calls != 2 {
		t.Fatalf("both patients must be dispatched, got %d", d.calls)
	}
	_ = hw1
	_ = hw2
}

func TestTriggerYellowAlert_DedupeSuppressedWhenNotified(t *testing.T) {
	pool := testPool(t)
	skipWithoutEmergencyDedupeColumns(t, pool)
	guardianUserID, _, _ := seedGuardianAndHW(t, pool)

	d := &fakeDispatcher{}
	svc := NewEmergencyService(pool, d, nil, nil)
	ctx := context.Background()

	req := &model.YellowAlertRequest{Symptoms: "pusing", ClientEventID: "evt-yellow-1"}
	first, err := svc.TriggerYellowAlert(ctx, guardianUserID, req)
	if err != nil {
		t.Fatalf("first yellow: %v", err)
	}
	second, err := svc.TriggerYellowAlert(ctx, guardianUserID, req)
	if err != nil {
		t.Fatalf("yellow retry: %v", err)
	}

	if first.Duplicate || !second.Duplicate {
		t.Fatalf("duplicate flags wrong: first=%v second=%v", first.Duplicate, second.Duplicate)
	}
	if d.calls != 1 {
		t.Fatalf("expected 1 dispatch (first attempt, notified_at then stamped), got %d", d.calls)
	}
	if second.ID != first.ID {
		t.Fatal("duplicate must resolve to the same patient's row")
	}
}
