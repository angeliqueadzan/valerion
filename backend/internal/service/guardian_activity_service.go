package service

import (
	"context"
	"errors"
	"fmt"
	"sort"
	"time"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/jackc/pgx/v5/pgxpool"
)

type GuardianActivityService struct {
	pool          *pgxpool.Pool
	encryptionKey string
}

func NewGuardianActivityService(pool *pgxpool.Pool, encryptionKey string) *GuardianActivityService {
	return &GuardianActivityService{pool: pool, encryptionKey: encryptionKey}
}

// periodSince converts the API's period query param to the cutoff time for
// GetActivityLog's three queries. Defaults to the start of today for any
// unrecognized value. A real time.Time query parameter, not a string built
// into the SQL text (that was the B4 finding in
// reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md — not
// exploitable since period only ever came from a closed switch, but still a
// literal violation of "parameterized queries only").
func periodSince(period string) time.Time {
	now := time.Now()
	switch period {
	case "week":
		return now.AddDate(0, 0, -7)
	case "month":
		return now.AddDate(0, 0, -30)
	default:
		return time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, now.Location())
	}
}

// GetActivityLog returns the full historical event log — SOS/Yellow Alerts,
// confirmed falls, dismissed fall detections, and medication adherence
// (including derived missed doses) — merged and sorted newest-first, for
// one HW linked to the calling Guardian. heartWarriorID must be one of that
// Guardian's own linked HWs (a Guardian may have up to
// MaxHeartWarriorsPerGuardian of them) — ownership is checked before any
// data is queried.
func (s *GuardianActivityService) GetActivityLog(ctx context.Context, guardianUserID, heartWarriorID, period string) ([]model.ActivityItem, error) {
	if heartWarriorID == "" {
		return nil, errors.New("heart_warrior_id wajib diisi")
	}
	linked, err := isHeartWarriorLinkedToGuardian(ctx, s.pool, guardianUserID, heartWarriorID)
	if err != nil {
		return nil, err
	}
	if !linked {
		return nil, ErrNotLinkedToGuardian
	}
	hwID := heartWarriorID
	since := periodSince(period)

	items := []model.ActivityItem{}

	// SOS / fall alerts (Red). lat/lng are *float64 — emergency_alerts.latitude/
	// longitude are nullable since migration 012 (a GPS-less SOS is valid, see
	// B3 in the audit report); scanning into a non-pointer float64 here would
	// error on the first such row. The row id feeds item 3's deterministic
	// sort tie-breaker.
	sosRows, err := s.pool.Query(ctx,
		`SELECT id, alert_type, latitude, longitude, status, created_at
		 FROM emergency_alerts
		 WHERE heart_warrior_id = $1 AND alert_type IN ('sos_manual', 'sos_auto_voice', 'fall_detected')
		   AND created_at >= $2
		 ORDER BY created_at DESC`, hwID, since,
	)
	if err != nil {
		return nil, err
	}
	for sosRows.Next() {
		var alertType, status string
		var lat, lng *float64
		var t model.ActivityItem
		if err := sosRows.Scan(&t.ID, &alertType, &lat, &lng, &status, &t.Timestamp); err != nil {
			sosRows.Close()
			return nil, err
		}
		t.Latitude = lat
		t.Longitude = lng
		if alertType == "fall_detected" {
			t.Type = "fall_detected"
			t.Title = "Jatuh Terdeteksi"
			if lat != nil && lng != nil {
				t.Detail = fmt.Sprintf("SOS terkirim • %.5f, %.5f", *lat, *lng)
			} else {
				t.Detail = "SOS terkirim"
			}
		} else {
			t.Type = "sos"
			t.Title = "SOS Darurat"
			if lat != nil && lng != nil {
				t.Detail = fmt.Sprintf("Lokasi: %.5f, %.5f", *lat, *lng)
			} else {
				t.Detail = "Lokasi tidak tersedia"
			}
		}
		items = append(items, t)
	}
	sosRows.Close()

	// Yellow Alerts
	yellowRows, err := s.pool.Query(ctx,
		`SELECT id, COALESCE(symptoms, ''), created_at
		 FROM yellow_alert_logs
		 WHERE heart_warrior_id = $1 AND created_at >= $2
		 ORDER BY created_at DESC`, hwID, since,
	)
	if err != nil {
		return nil, err
	}
	for yellowRows.Next() {
		var t model.ActivityItem
		if err := yellowRows.Scan(&t.ID, &t.Detail, &t.Timestamp); err != nil {
			yellowRows.Close()
			return nil, err
		}
		t.Type = "yellow_alert"
		t.Title = "Yellow Alert"
		if t.Detail == "" {
			t.Detail = "Gejala pra-sinkop dilaporkan"
		}
		items = append(items, t)
	}
	yellowRows.Close()

	// Dismissed fall detections (FR-05, FR-22). Informational only: no SOS was
	// sent and no FCM is raised for these. detected_at vs cancelled_at is
	// deliberately not shown as two separate times — the Guardian only needs
	// to know a detection happened and was dismissed by the patient.
	cancelRows, err := s.pool.Query(ctx,
		`SELECT id, cancelled_at
		 FROM fall_cancellations
		 WHERE heart_warrior_id = $1 AND cancelled_at >= $2
		 ORDER BY cancelled_at DESC`, hwID, since,
	)
	if err != nil {
		return nil, err
	}
	for cancelRows.Next() {
		var t model.ActivityItem
		if err := cancelRows.Scan(&t.ID, &t.Timestamp); err != nil {
			cancelRows.Close()
			return nil, err
		}
		t.Type = "fall_cancelled"
		t.Title = "Deteksi jatuh dibatalkan"
		t.Detail = "Heart Warrior menekan \"SAYA BAIK-BAIK SAJA\" - tidak ada SOS dikirim"
		items = append(items, t)
	}
	cancelRows.Close()

	// Medication adherence (FR-11). Statuses are DERIVED at read time
	// (decision D3): the table holds explicit confirmations only, and a dose
	// with no confirmation becomes "terlewat" once its grace window passes.
	// medication_name is decrypted inside loadAdherenceInputs (migration 014).
	now := time.Now()
	schedules, records, err := loadAdherenceInputs(ctx, s.pool, s.encryptionKey, hwID, since)
	if err != nil {
		return nil, err
	}
	for _, d := range DeriveDoseStatuses(since, now, now, schedules, records, missedGrace) {
		var t model.ActivityItem
		switch d.Status {
		case AdherencePending:
			continue // not an event yet — nothing happened and nothing was missed
		case model.AdherenceMissed:
			t.Type = "missed_dose"
			t.Title = fmt.Sprintf("%s terlewat", d.MedicationName)
			t.Detail = "Tidak dikonfirmasi"
			// The moment the dose actually became "missed", not the slot
			// itself, so the timeline stays in real chronological order.
			t.Timestamp = d.SlotAt.Add(missedGrace)
		case model.AdherenceLate:
			t.Type = "medication"
			t.Title = fmt.Sprintf("%s diminum", d.MedicationName)
			t.Detail = "Terlambat"
			t.Timestamp = d.RecordedAt
		default:
			t.Type = "medication"
			t.Title = fmt.Sprintf("%s diminum", d.MedicationName)
			t.Detail = "Tepat waktu"
			t.Timestamp = d.RecordedAt
		}
		// Item 3: derived events have no row id — the schedule id is the
		// stable per-schedule tie-breaker key.
		t.ID = d.ScheduleID
		items = append(items, t)
	}

	// Item 3: deterministic order, newest first. Equal timestamps (two events
	// in one request burst, seeded Bab 4 rows) break by type, then by source
	// row id — previously a single-key sort left ties in query order, which
	// could reorder between two calls.
	sort.SliceStable(items, func(i, j int) bool {
		if !items[i].Timestamp.Equal(items[j].Timestamp) {
			return items[i].Timestamp.After(items[j].Timestamp)
		}
		if items[i].Type != items[j].Type {
			return items[i].Type < items[j].Type
		}
		return items[i].ID < items[j].ID
	})

	return items, nil
}
