package service

import (
	"context"
	"errors"
	"fmt"
	"log"
	"strconv"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

type EmergencyService struct {
	pool         *pgxpool.Pool
	notification *NotificationService
}

func NewEmergencyService(pool *pgxpool.Pool, notification *NotificationService) *EmergencyService {
	return &EmergencyService{pool: pool, notification: notification}
}

const emergencyAlertColumns = `id, heart_warrior_id, alert_type, alert_level, latitude, longitude, status, COALESCE(symptom_reported, ''), COALESCE(battery_level, 0), created_at`

// formatCoord renders a nullable coordinate for the FCM data payload (string
// values only). Empty string when absent — the Guardian-side FCM handler
// (not yet implemented, see docs/FCM_STATUS.md) must treat "" as "no
// location available", not parse it as 0.
func formatCoord(v *float64) string {
	if v == nil {
		return ""
	}
	return strconv.FormatFloat(*v, 'f', 6, 64)
}

func scanEmergencyAlert(row pgx.Row) (*model.EmergencyAlert, error) {
	var a model.EmergencyAlert
	err := row.Scan(
		&a.ID, &a.HeartWarriorID, &a.AlertType, &a.AlertLevel,
		&a.Latitude, &a.Longitude, &a.Status, &a.SymptomReported, &a.BatteryLevel, &a.CreatedAt,
	)
	if err != nil {
		return nil, err
	}
	return &a, nil
}

// hwContext bundles the identifiers the emergency paths repeatedly need.
type hwContext struct {
	ProfileID  string
	UserID     string
	FullName   string
	GuardianID *string // users.id of the linked Guardian, nil if unpaired
}

func (s *EmergencyService) hwContextByUser(ctx context.Context, hwUserID string) (*hwContext, error) {
	var h hwContext
	err := s.pool.QueryRow(ctx,
		`SELECT id, user_id, full_name, guardian_id FROM heart_warrior_profiles WHERE user_id = $1`,
		hwUserID,
	).Scan(&h.ProfileID, &h.UserID, &h.FullName, &h.GuardianID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, errors.New("heart warrior profile not found")
	}
	if err != nil {
		return nil, fmt.Errorf("load heart warrior context: %w", err)
	}
	return &h, nil
}

// TriggerSOS records a Red Alert and pushes a high-priority FCM to the linked
// Guardian. A fall-sourced SOS also writes fall_events (AGENTS.md <sos-flow>).
func (s *EmergencyService) TriggerSOS(ctx context.Context, hwUserID string, req *model.SOSRequest) (*model.EmergencyAlert, error) {
	hw, err := s.hwContextByUser(ctx, hwUserID)
	if err != nil {
		return nil, err
	}

	alertType := req.Source
	if alertType == "" {
		alertType = model.AlertTypeSOSManual
	}

	alert, err := scanEmergencyAlert(s.pool.QueryRow(ctx, `
		INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, latitude, longitude, status, battery_level)
		VALUES ($1, $2, 'red', $3, $4, 'active', $5)
		RETURNING `+emergencyAlertColumns,
		hw.ProfileID, alertType, req.Latitude, req.Longitude, req.BatteryLevel))
	if err != nil {
		return nil, fmt.Errorf("insert sos alert: %w", err)
	}

	if alertType == model.AlertTypeFallDetected {
		if _, err := s.pool.Exec(ctx,
			`INSERT INTO fall_events (heart_warrior_id, latitude, longitude, battery_level) VALUES ($1, $2, $3, $4)`,
			hw.ProfileID, req.Latitude, req.Longitude, req.BatteryLevel,
		); err != nil {
			// Non-fatal: the alert + FCM are what matter on the DARURAT path.
			log.Printf("[emergency] fall_events insert failed: %v", err)
		}
	}

	name := req.PatientName
	if name == "" {
		name = hw.FullName
	}
	if hw.GuardianID != nil {
		_ = s.notification.SendToUsers(ctx, []string{*hw.GuardianID},
			"SOS Darurat", name+" membutuhkan bantuan segera.",
			map[string]string{
				"type":          "sos",
				"alert_id":      alert.ID,
				"latitude":      formatCoord(req.Latitude),
				"longitude":     formatCoord(req.Longitude),
				"patient_name":  name,
				"battery_level": strconv.Itoa(req.BatteryLevel),
			}, "high")
	}

	return alert, nil
}

// TriggerYellowAlert records the preventive-tier alert and sends the Guardian a
// SILENT FCM with the reported symptom transcript (AGENTS.md <yellow-alert>).
func (s *EmergencyService) TriggerYellowAlert(ctx context.Context, hwUserID string, req *model.YellowAlertRequest) (*model.EmergencyAlert, error) {
	hw, err := s.hwContextByUser(ctx, hwUserID)
	if err != nil {
		return nil, err
	}

	triggerSource := req.TriggerSource
	if triggerSource == "" {
		triggerSource = "voice"
	}

	alert, err := scanEmergencyAlert(s.pool.QueryRow(ctx, `
		INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, latitude, longitude, status, symptom_reported)
		VALUES ($1, 'yellow_alert', 'yellow', $2, $3, 'active', $4)
		RETURNING `+emergencyAlertColumns,
		hw.ProfileID, req.Latitude, req.Longitude, nullIfEmpty(req.Symptoms)))
	if err != nil {
		return nil, fmt.Errorf("insert yellow alert: %w", err)
	}

	if _, err := s.pool.Exec(ctx,
		`INSERT INTO yellow_alert_logs (heart_warrior_id, symptoms, trigger_source, latitude, longitude)
		 VALUES ($1, $2, $3, $4, $5)`,
		hw.ProfileID, nullIfEmpty(req.Symptoms), triggerSource, req.Latitude, req.Longitude,
	); err != nil {
		log.Printf("[emergency] yellow_alert_logs insert failed: %v", err)
	}

	if hw.GuardianID != nil {
		_ = s.notification.SendToUsers(ctx, []string{*hw.GuardianID},
			"Yellow Alert", hw.FullName+" melaporkan gejala pra-sinkop.",
			map[string]string{
				"type":       "yellow_alert",
				"alert_id":   alert.ID,
				"transcript": req.Symptoms,
				"latitude":   formatCoord(req.Latitude),
				"longitude":  formatCoord(req.Longitude),
			}, "silent")
	}

	return alert, nil
}

// GetAlerts lists alerts for the caller's own HW (HW role), or for one HW
// linked to the calling Guardian (Guardian role — heartWarriorID is required
// and ownership is checked, since a Guardian may have more than one linked
// HW).
func (s *EmergencyService) GetAlerts(ctx context.Context, userID, role, heartWarriorID string) ([]model.EmergencyAlert, error) {
	var hwProfileID string
	var err error
	if role == model.RoleGuardian {
		if heartWarriorID == "" {
			return nil, errors.New("heart_warrior_id wajib diisi")
		}
		var linked bool
		linked, err = isHeartWarriorLinkedToGuardian(ctx, s.pool, userID, heartWarriorID)
		if err != nil {
			return nil, err
		}
		if !linked {
			return nil, ErrNotLinkedToGuardian
		}
		hwProfileID = heartWarriorID
	} else {
		hwProfileID, err = heartWarriorProfileIDForUser(ctx, s.pool, userID)
	}
	if err != nil {
		return nil, err
	}

	rows, err := s.pool.Query(ctx,
		`SELECT `+emergencyAlertColumns+` FROM emergency_alerts
		 WHERE heart_warrior_id = $1 ORDER BY created_at DESC LIMIT 100`, hwProfileID)
	if err != nil {
		return nil, fmt.Errorf("query alerts: %w", err)
	}
	defer rows.Close()

	alerts := []model.EmergencyAlert{}
	for rows.Next() {
		a, err := scanEmergencyAlert(rows)
		if err != nil {
			return nil, err
		}
		alerts = append(alerts, *a)
	}
	return alerts, rows.Err()
}

// UpdateAlertStatus updates one alert belonging to the caller's own HW (HW
// role), or to one HW linked to the calling Guardian (Guardian role —
// heartWarriorID is required and ownership is checked).
func (s *EmergencyService) UpdateAlertStatus(ctx context.Context, userID, role, heartWarriorID, alertID, status string) error {
	var hwProfileID string
	var err error
	if role == model.RoleGuardian {
		if heartWarriorID == "" {
			return errors.New("heart_warrior_id wajib diisi")
		}
		var linked bool
		linked, err = isHeartWarriorLinkedToGuardian(ctx, s.pool, userID, heartWarriorID)
		if err != nil {
			return err
		}
		if !linked {
			return ErrNotLinkedToGuardian
		}
		hwProfileID = heartWarriorID
	} else {
		hwProfileID, err = heartWarriorProfileIDForUser(ctx, s.pool, userID)
	}
	if err != nil {
		return err
	}

	tag, err := s.pool.Exec(ctx,
		`UPDATE emergency_alerts SET status = $1 WHERE id = $2 AND heart_warrior_id = $3`,
		status, alertID, hwProfileID)
	if err != nil {
		return fmt.Errorf("update alert status: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return errors.New("alert not found")
	}
	return nil
}

func (s *EmergencyService) RegisterFCMToken(ctx context.Context, userID, token string) error {
	tag, err := s.pool.Exec(ctx, `UPDATE users SET fcm_token = $1 WHERE id = $2`, token, userID)
	if err != nil {
		return fmt.Errorf("register fcm token: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return errors.New("user not found")
	}
	return nil
}

// RecordFallCancellation logs a fall detection the HW dismissed
// ("SAYA BAIK-BAIK SAJA") before SOS was sent. cancelled_at defaults to
// NOW() in the schema. Ground-truth data for Bab 4 fall-detection
// evaluation — deliberately outside the SOS/emergency pipeline: no alert
// row, no FCM, and not shown in the Guardian activity feed.
func (s *EmergencyService) RecordFallCancellation(ctx context.Context, hwUserID string, detectedAt time.Time) (*model.FallCancellation, error) {
	hwProfileID, err := heartWarriorProfileIDForUser(ctx, s.pool, hwUserID)
	if err != nil {
		return nil, err
	}

	var c model.FallCancellation
	err = s.pool.QueryRow(ctx, `
		INSERT INTO fall_cancellations (heart_warrior_id, detected_at)
		VALUES ($1, $2)
		RETURNING id, heart_warrior_id, detected_at, cancelled_at`,
		hwProfileID, detectedAt,
	).Scan(&c.ID, &c.HeartWarriorID, &c.DetectedAt, &c.CancelledAt)
	if err != nil {
		return nil, fmt.Errorf("insert fall cancellation: %w", err)
	}
	return &c, nil
}

// GetFallCancellations lists the caller's own dismissed fall detections,
// newest first, for Bab 4 analysis (HW role only — a HW reads only their
// own rows, resolved from the JWT context).
func (s *EmergencyService) GetFallCancellations(ctx context.Context, hwUserID string) ([]model.FallCancellation, error) {
	hwProfileID, err := heartWarriorProfileIDForUser(ctx, s.pool, hwUserID)
	if err != nil {
		return nil, err
	}

	rows, err := s.pool.Query(ctx, `
		SELECT id, heart_warrior_id, detected_at, cancelled_at FROM fall_cancellations
		WHERE heart_warrior_id = $1 ORDER BY cancelled_at DESC LIMIT 100`, hwProfileID)
	if err != nil {
		return nil, fmt.Errorf("query fall cancellations: %w", err)
	}
	defer rows.Close()

	cancellations := []model.FallCancellation{}
	for rows.Next() {
		var c model.FallCancellation
		if err := rows.Scan(&c.ID, &c.HeartWarriorID, &c.DetectedAt, &c.CancelledAt); err != nil {
			return nil, err
		}
		cancellations = append(cancellations, c)
	}
	return cancellations, rows.Err()
}
