package service

import (
	"fmt"
	"context"
	"errors"
	"sort"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/jackc/pgx/v5/pgxpool"
)

type GuardianActivityService struct {
	pool *pgxpool.Pool
}

func NewGuardianActivityService(pool *pgxpool.Pool) *GuardianActivityService {
	return &GuardianActivityService{pool: pool}
}

// periodInterval maps the API's period query param to a Postgres interval.
// Defaults to "today" for any unrecognized value.
func periodInterval(period string) string {
	switch period {
	case "week":
		return "7 days"
	case "month":
		return "30 days"
	default:
		return "today"
	}
}

// GetActivityLog returns the Guardian's full historical event log for their
// linked HW — SOS/Yellow Alerts, medication adherence, and fall events —
// merged and sorted newest-first.
func (s *GuardianActivityService) GetActivityLog(ctx context.Context, guardianUserID, period string) ([]model.ActivityItem, error) {
	var hwID string
	err := s.pool.QueryRow(ctx,
		`SELECT id FROM heart_warrior_profiles WHERE guardian_id = $1`, guardianUserID,
	).Scan(&hwID)
	if err != nil {
		return nil, errors.New("no linked heart warrior found")
	}

	interval := periodInterval(period)
	var sinceClause string
	if interval == "today" {
		sinceClause = "CURRENT_DATE"
	} else {
		sinceClause = fmt.Sprintf("NOW() - INTERVAL '%s'", interval)
	}

	items := []model.ActivityItem{}

	// SOS / fall alerts (Red)
	sosRows, err := s.pool.Query(ctx,
		fmt.Sprintf(`SELECT alert_type, latitude, longitude, status, created_at
		 FROM emergency_alerts
		 WHERE heart_warrior_id = $1 AND alert_type IN ('sos_manual', 'sos_auto_voice', 'fall_detected')
		   AND created_at >= %s
		 ORDER BY created_at DESC`, sinceClause), hwID,
	)
	if err != nil {
		return nil, err
	}
	for sosRows.Next() {
		var alertType, status string
		var lat, lng float64
		var createdAt = items // placeholder to satisfy compiler removed below
		_ = createdAt
		var ts = model.ActivityItem{}.Timestamp
		_ = ts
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
			t.Detail = fmt.Sprintf("Lokasi: %.5f, %.5f", lat, lng)
		}
		items = append(items, t)
	}
	sosRows.Close()

	// Yellow Alerts
	yellowRows, err := s.pool.Query(ctx,
		fmt.Sprintf(`SELECT COALESCE(symptoms, ''), created_at
		 FROM yellow_alert_logs
		 WHERE heart_warrior_id = $1 AND created_at >= %s
		 ORDER BY created_at DESC`, sinceClause), hwID,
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
		fmt.Sprintf(`SELECT ms.medication_name, mar.status, mar.recorded_at
		 FROM medication_adherence_records mar
		 JOIN medication_schedules ms ON ms.id = mar.medication_schedule_id
		 WHERE ms.heart_warrior_id = $1 AND mar.recorded_at >= %s
		 ORDER BY mar.recorded_at DESC`, sinceClause), hwID,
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
