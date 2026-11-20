package service

import (
	"context"
	"testing"
)

// Item 3: the timeline must be deterministic. Equal timestamps happen for
// real (two events in one request burst, seeded Bab 4 rows); the previous
// single-key sort left those ties in query order, which could reorder
// between two calls. The new comparator breaks ties by type, then by source
// row id. DB-dependent, skip pattern like every other integration test.
//
// Both tests insert their tied rows in a single statement (NOW() is the
// transaction timestamp, so both rows share the exact same created_at —
// two separate statements would drift microseconds apart and dodge the tie).

func TestGetActivityLog_SameTimestampTiesAreDeterministic(t *testing.T) {
	pool := testPool(t)
	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)
	ctx := context.Background()

	// Two SOS rows with an identical created_at (date_trunc pins both to the
	// same minute), ids chosen so lexicographic order deliberately differs
	// from insertion order.
	if _, err := pool.Exec(ctx, `
		INSERT INTO emergency_alerts (id, heart_warrior_id, alert_type, alert_level, status, created_at)
		VALUES
			('99999999-9999-9999-9999-999999999999', $1, 'sos_manual', 'red', 'active', date_trunc('minute', NOW())),
			('11111111-1111-1111-1111-111111111111', $1, 'sos_manual', 'red', 'active', date_trunc('minute', NOW()))`,
		hwProfileID); err != nil {
		t.Fatalf("seed tied sos rows: %v", err)
	}

	svc := NewGuardianActivityService(pool, testEncryptionKey)

	first, err := svc.GetActivityLog(ctx, guardianUserID, hwProfileID, "week")
	if err != nil {
		t.Fatalf("first GetActivityLog: %v", err)
	}
	second, err := svc.GetActivityLog(ctx, guardianUserID, hwProfileID, "week")
	if err != nil {
		t.Fatalf("second GetActivityLog: %v", err)
	}

	if len(first) < 2 {
		t.Fatalf("expected the two tied SOS rows, got %d items", len(first))
	}
	if len(first) != len(second) {
		t.Fatalf("two calls returned different lengths: %d vs %d", len(first), len(second))
	}

	// Deterministic across calls.
	for i := range first {
		if first[i].ID != second[i].ID {
			t.Fatalf("the two calls reordered at item %d: %s vs %s — ties must be stable",
				i, first[i].ID, second[i].ID)
		}
	}

	// Tie-breaker = row id ascending within the equal-timestamp group.
	if first[0].ID != "11111111-1111-1111-1111-111111111111" || first[1].ID != "99999999-9999-9999-9999-999999999999" {
		t.Fatalf("equal timestamps must sort by id ascending, got %s then %s",
			first[0].ID, first[1].ID)
	}
}

func TestGetActivityLog_SameTimestampDifferentTypesBreakByType(t *testing.T) {
	pool := testPool(t)
	guardianUserID, _, hwProfileID := seedGuardianAndHW(t, pool)
	ctx := context.Background()

	// One SOS (type "sos") and one Yellow Alert (type "yellow_alert") sharing
	// one instant (both pinned to the same minute): type ascending puts "sos"
	// before "yellow_alert".
	if _, err := pool.Exec(ctx, `
		INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, status, created_at)
		VALUES ($1, 'sos_manual', 'red', 'active', date_trunc('minute', NOW()))`,
		hwProfileID); err != nil {
		t.Fatalf("seed sos: %v", err)
	}
	if _, err := pool.Exec(ctx, `
		INSERT INTO yellow_alert_logs (heart_warrior_id, symptoms, trigger_source, created_at)
		VALUES ($1, 'pusing', 'voice', date_trunc('minute', NOW()))`,
		hwProfileID); err != nil {
		t.Fatalf("seed yellow: %v", err)
	}

	svc := NewGuardianActivityService(pool, testEncryptionKey)
	items, err := svc.GetActivityLog(ctx, guardianUserID, hwProfileID, "week")
	if err != nil {
		t.Fatalf("GetActivityLog: %v", err)
	}

	if len(items) != 2 {
		t.Fatalf("expected exactly the tied pair, got %d items", len(items))
	}
	if items[0].Type != "sos" || items[1].Type != "yellow_alert" {
		t.Fatalf("type tie-breaker wrong: %v before %v", items[0].Type, items[1].Type)
	}
}
