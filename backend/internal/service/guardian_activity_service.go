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
	pool *pgxpool.Pool
}

func NewGuardianActivityService(pool *pgxpool.Pool) *GuardianActivityService {
	return &GuardianActivityService{pool: pool}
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
// medication adherence, and fall events — merged and sorted newest-first, for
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
	// error on the first such row.
	sosRows, err := s.pool.Query(ctx,
		`SELECT alert_type, latitude, longitude, status, created_at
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
		if err := sosRows.Scan(&alertType, &lat, &lng, &status, &t.Timestamp); err != nil {
			sosRows.Close()
			return nil, err
		}
		if alertType == "fall_detected" {
			t.Type = "fall_detected"
			t.Title = "Jatuh Terdeteksi"
			t.Detail = "SOS terkirim"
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
		`SELECT COALESCE(symptoms, ''), created_at
		 FROM yellow_alert_logs
		 WHERE heart_warrior_id = $1 AND created_at >= $2
		 ORDER BY created_at DESC`, hwID, since,
	)
	if err != nil {
		return nil, err
	}
	for yellowRows.Next() {
		var t model.ActivityItem
		if err := yellowRows.Scan(&t.Detail, &t.Timestamp); err != nil {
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

	// Medication adherence
	medRows, err := s.pool.Query(ctx,
		`SELECT ms.medication_name, mar.status, mar.recorded_at
		 FROM medication_adherence_records mar
		 JOIN medication_schedules ms ON ms.id = mar.medication_schedule_id
		 WHERE ms.heart_warrior_id = $1 AND mar.recorded_at >= $2
		 ORDER BY mar.recorded_at DESC`, hwID, since,
	)
	if err != nil {
		return nil, err
	}
	for medRows.Next() {
		var medName, status string
		var t model.ActivityItem
		if err := medRows.Scan(&medName, &status, &t.Timestamp); err != nil {
			medRows.Close()
			return nil, err
		}
		switch status {
		case "missed":
			t.Type = "missed_dose"
			t.Title = fmt.Sprintf("%s terlewat", medName)
			t.Detail = "Tidak dikonfirmasi"
		case "late":
			t.Type = "medication"
			t.Title = fmt.Sprintf("%s diminum", medName)
			t.Detail = "Terlambat"
		default:
			t.Type = "medication"
			t.Title = fmt.Sprintf("%s diminum", medName)
			t.Detail = "Tepat waktu"
		}
		items = append(items, t)
	}
	medRows.Close()

	sort.Slice(items, func(i, j int) bool {
		return items[i].Timestamp.After(items[j].Timestamp)
	})

	return items, nil
}
