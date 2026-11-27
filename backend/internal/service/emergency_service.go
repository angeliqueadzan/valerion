package service

import (
	"context"
	"errors"
	"fmt"
	"log"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

// ErrTestSOSNotAllowed is returned when a client sends is_test=true from an
// account that is not in TEST_SOS_USER_IDS. Mapped to 403 by the handler.
var ErrTestSOSNotAllowed = errors.New("test SOS is not allowed for this account")

type EmergencyService struct {
	pool                 *pgxpool.Pool
	notification         alertDispatcher
	guardianNotification *GuardianNotificationService
	testSOSUsers         []string
}

func NewEmergencyService(pool *pgxpool.Pool, notification alertDispatcher, guardianNotification *GuardianNotificationService, testSOSUsers []string) *EmergencyService {
	return &EmergencyService{
		pool:                 pool,
		notification:         notification,
		guardianNotification: guardianNotification,
		testSOSUsers:         testSOSUsers,
	}
}

// alertDispatcher is the narrow slice of *NotificationService the emergency
// and voice alert paths need. Declared at the consumer (AGENTS.md §3.2): the
// concrete *NotificationService satisfies it implicitly, and tests substitute
// a fake to exercise failure handling without a Firebase client or database.
type alertDispatcher interface {
	SendToUsers(ctx context.Context, userIDs []string, hwID, title, body string, data map[string]string, priority string) error
}

// notifyGuardiansBestEffort logs a dispatch failure and moves on: losing the
// push must never fail the alert itself (fail-open, NFR-11) — the persisted
// inbox row is the durable channel, this push is the timely one. Before this
// helper the dispatch error was discarded with `_ =`, so the recipient-lookup
// phase (the only part of SendToUsers that can return an error) could fail
// with no trace at all (audit S-2).
func notifyGuardiansBestEffort(ctx context.Context, d alertDispatcher, userIDs []string, hwID, title, body string, data map[string]string, priority, category string) {
	if err := d.SendToUsers(ctx, userIDs, hwID, title, body, data, priority); err != nil {
		log.Printf("[emergency] FCM dispatch failed (%s): %v", category, err)
	}
}

// notifyInbox persists an alert for the Guardian's inbox. FCM can be missed
// (offline, dead token), so the inbox is the durable channel (FR-08). A failure
// is logged, never returned: it must not break the alert response.
func (s *EmergencyService) notifyInbox(ctx context.Context, hwID, notifType, title, detail string) {
	if s.guardianNotification == nil {
		return
	}
	if err := s.guardianNotification.Create(ctx, hwID, notifType, title, detail); err != nil {
		log.Printf("[emergency] inbox insert failed (%s): %v", notifType, err)
	}
}

// duplicateAlertForPatient returns the same-patient alert row that already
// carries clientEventID, plus whether its notified_at is set. Scoped by
// heart_warrior_id per the approved 5e design: one patient's id can never
// read — or swallow — another patient's alert. (nil, false, nil) when no row
// exists yet.
func (s *EmergencyService) duplicateAlertForPatient(ctx context.Context, hwProfileID, clientEventID string) (*model.EmergencyAlert, bool, error) {
	var a model.EmergencyAlert
	var notifiedAt *time.Time
	err := s.pool.QueryRow(ctx, `
		SELECT id, heart_warrior_id, alert_type, alert_level, latitude, longitude, status,
		       COALESCE(symptom_reported, ''), COALESCE(battery_level, 0), created_at, notified_at
		FROM emergency_alerts
		WHERE heart_warrior_id = $1 AND client_event_id = $2`,
		hwProfileID, clientEventID,
	).Scan(&a.ID, &a.HeartWarriorID, &a.AlertType, &a.AlertLevel, &a.Latitude, &a.Longitude,
		&a.Status, &a.SymptomReported, &a.BatteryLevel, &a.CreatedAt, &notifiedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, fmt.Errorf("load duplicate alert: %w", err)
	}
	return &a, notifiedAt != nil, nil
}

// markAlertNotified stamps notified_at after the dispatch phase (FCM + inbox)
// completes — best-effort per the approved 5e design: a failure here must
// never fail the alert request. The rescue rule turns a missing stamp into a
// re-dispatch on the next duplicate, which is the safe direction.
func (s *EmergencyService) markAlertNotified(ctx context.Context, category, alertID string) {
	if _, err := s.pool.Exec(ctx,
		`UPDATE emergency_alerts SET notified_at = NOW() WHERE id = $1 AND notified_at IS NULL`,
		alertID); err != nil {
		log.Printf("[emergency] notified_at update failed (%s): %v", category, err)
	}
}

// truncateRunes caps user-supplied text by characters, not bytes, so a
// multi-byte symptom transcript cannot end mid-rune.
func truncateRunes(s string, max int) string {
	r := []rune(s)
	if len(r) <= max {
		return s
	}
	return string(r[:max]) + "…"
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
	// Fail fast, before any DB read: an unlisted account must not be able to
	// probe this path, and the rule must be testable without a database.
	if req.IsTest && !slices.Contains(s.testSOSUsers, hwUserID) {
		return nil, ErrTestSOSNotAllowed
	}

	hw, err := s.hwContextByUser(ctx, hwUserID)
	if err != nil {
		return nil, err
	}

	alertType := req.Source
	if alertType == "" {
		alertType = model.AlertTypeSOSManual
	}

	if req.IsTest {
		if _, err := s.pool.Exec(ctx, `
			INSERT INTO fall_events_test (heart_warrior_id, latitude, longitude, battery_level, trial_label)
			VALUES ($1, $2, $3, $4, $5)`,
			hw.ProfileID, req.Latitude, req.Longitude, req.BatteryLevel, req.TrialLabel,
		); err != nil {
			return nil, fmt.Errorf("insert fall_events_test: %w", err)
		}
		// No emergency_alerts row and no FCM: a test trial must never wake a
		// real Guardian or pollute production alert analytics.
		return &model.EmergencyAlert{
			HeartWarriorID: hw.ProfileID,
			AlertType:      alertType,
			AlertLevel:     "red",
		}, nil
	}

	// S-4/5e: id-scoped dedupe. The client generates client_event_id once per
	// logical alert and reuses it across retries; the partial unique index
	// (heart_warrior_id, client_event_id) absorbs the conflicting insert, and
	// the rescue rule below decides whether the Guardian is notified again.
	clientEventID := strings.TrimSpace(req.ClientEventID)

	var alert *model.EmergencyAlert
	var duplicate bool
	var duplicateNotified bool
	if clientEventID != "" {
		a, err := scanEmergencyAlert(s.pool.QueryRow(ctx, `
			INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, latitude, longitude, status, battery_level, client_event_id)
			VALUES ($1, $2, 'red', $3, $4, 'active', $5, NULLIF($6, ''))
			ON CONFLICT (heart_warrior_id, client_event_id) WHERE client_event_id IS NOT NULL DO NOTHING
			RETURNING `+emergencyAlertColumns,
			hw.ProfileID, alertType, req.Latitude, req.Longitude, req.BatteryLevel, clientEventID))
		switch {
		case err == nil:
			alert = a
		case errors.Is(err, pgx.ErrNoRows):
			// Lost the insert: the first attempt of THIS logical alert already
			// has a row. Only ever read back the SAME patient's row.
			existing, notified, derr := s.duplicateAlertForPatient(ctx, hw.ProfileID, clientEventID)
			if derr != nil {
				return nil, derr
			}
			if existing == nil {
				// Unreachable with migration 019 applied (a conflict implies
				// the row exists). Fail loudly on a pre-019 DB rather than
				// silently dropping the alert.
				return nil, fmt.Errorf("sos dedupe: conflict without existing row — is migration 019 applied?")
			}
			alert, duplicate, duplicateNotified = existing, true, notified
		default:
			return nil, fmt.Errorf("insert sos alert: %w", err)
		}
	} else {
		a, err := scanEmergencyAlert(s.pool.QueryRow(ctx, `
			INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, latitude, longitude, status, battery_level)
			VALUES ($1, $2, 'red', $3, $4, 'active', $5)
			RETURNING `+emergencyAlertColumns,
			hw.ProfileID, alertType, req.Latitude, req.Longitude, req.BatteryLevel))
		if err != nil {
			return nil, fmt.Errorf("insert sos alert: %w", err)
		}
		alert = a
	}
	alert.Duplicate = duplicate

	// A duplicate must not double-write the fall-event log either.
	if !duplicate && alertType == model.AlertTypeFallDetected {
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
		switch {
		case duplicate && duplicateNotified:
			// 5e: the first attempt's dispatch completed (notified_at set) —
			// the retry is fully absorbed. Separate log category per the
			// approved design.
			log.Printf("[emergency] duplicate sos suppressed (sos_duplicate_notified): dispatch already completed, alert_id=%s", alert.ID)
		default:
			if duplicate && !duplicateNotified {
				// 5e rescue rule: notified_at NULL means the first delivery
				// never completed (crash between insert and stamp) — dispatch
				// AGAIN. Safety bias: a duplicate notification is better
				// than an SOS that never reached the Guardian.
				log.Printf("[emergency] duplicate sos re-dispatched (sos_duplicate_unnotified): first dispatch never completed, alert_id=%s", alert.ID)
			}
			notifyGuardiansBestEffort(ctx, s.notification, []string{*hw.GuardianID}, hw.ProfileID,
				"SOS Darurat", name+" membutuhkan bantuan segera.",
				map[string]string{
					"type":          "sos",
					"alert_id":      alert.ID,
					"latitude":      formatCoord(req.Latitude),
					"longitude":     formatCoord(req.Longitude),
					"patient_name":  name,
					"battery_level": strconv.Itoa(req.BatteryLevel),
				}, "high", "sos")
			s.notifyInbox(ctx, hw.ProfileID, model.NotificationSOS,
				"SOS Darurat", name+" membutuhkan bantuan segera.")
		}
	}
	// Dispatch phase done — stamp notified_at (best-effort; see
	// markAlertNotified). Set even when GuardianID is nil: nothing could be
	// dispatched for this row, now or later.
	s.markAlertNotified(ctx, "sos", alert.ID)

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

	// S-4/5e: same id-scoped dedupe as TriggerSOS — the Yellow Alert client
	// also reuses one client_event_id across retries.
	clientEventID := strings.TrimSpace(req.ClientEventID)

	var alert *model.EmergencyAlert
	var duplicate bool
	var duplicateNotified bool
	if clientEventID != "" {
		a, err := scanEmergencyAlert(s.pool.QueryRow(ctx, `
			INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, latitude, longitude, status, symptom_reported, client_event_id)
			VALUES ($1, 'yellow_alert', 'yellow', $2, $3, 'active', $4, NULLIF($5, ''))
			ON CONFLICT (heart_warrior_id, client_event_id) WHERE client_event_id IS NOT NULL DO NOTHING
			RETURNING `+emergencyAlertColumns,
			hw.ProfileID, req.Latitude, req.Longitude, nullIfEmpty(req.Symptoms), clientEventID))
		switch {
		case err == nil:
			alert = a
		case errors.Is(err, pgx.ErrNoRows):
			existing, notified, derr := s.duplicateAlertForPatient(ctx, hw.ProfileID, clientEventID)
			if derr != nil {
				return nil, derr
			}
			if existing == nil {
				return nil, fmt.Errorf("yellow dedupe: conflict without existing row — is migration 019 applied?")
			}
			alert, duplicate, duplicateNotified = existing, true, notified
		default:
			return nil, fmt.Errorf("insert yellow alert: %w", err)
		}
	} else {
		a, err := scanEmergencyAlert(s.pool.QueryRow(ctx, `
			INSERT INTO emergency_alerts (heart_warrior_id, alert_type, alert_level, latitude, longitude, status, symptom_reported)
			VALUES ($1, 'yellow_alert', 'yellow', $2, $3, 'active', $4)
			RETURNING `+emergencyAlertColumns,
			hw.ProfileID, req.Latitude, req.Longitude, nullIfEmpty(req.Symptoms)))
		if err != nil {
			return nil, fmt.Errorf("insert yellow alert: %w", err)
		}
		alert = a
	}
	alert.Duplicate = duplicate

	// A duplicate must not double-write the voice/log trail either.
	if !duplicate {
		if _, err := s.pool.Exec(ctx,
			`INSERT INTO yellow_alert_logs (heart_warrior_id, symptoms, trigger_source, latitude, longitude)
			 VALUES ($1, $2, $3, $4, $5)`,
			hw.ProfileID, nullIfEmpty(req.Symptoms), triggerSource, req.Latitude, req.Longitude,
		); err != nil {
			log.Printf("[emergency] yellow_alert_logs insert failed: %v", err)
		}
	}

	if hw.GuardianID != nil {
		switch {
		case duplicate && duplicateNotified:
			log.Printf("[emergency] duplicate yellow suppressed (yellow_duplicate_notified): dispatch already completed, alert_id=%s", alert.ID)
		default:
			if duplicate && !duplicateNotified {
				log.Printf("[emergency] duplicate yellow re-dispatched (yellow_duplicate_unnotified): first dispatch never completed, alert_id=%s", alert.ID)
			}
			notifyGuardiansBestEffort(ctx, s.notification, []string{*hw.GuardianID}, hw.ProfileID,
				"Yellow Alert", hw.FullName+" melaporkan gejala pra-sinkop.",
				map[string]string{
					"type":       "yellow_alert",
					"alert_id":   alert.ID,
					"transcript": req.Symptoms,
					"latitude":   formatCoord(req.Latitude),
					"longitude":  formatCoord(req.Longitude),
				}, "silent", "yellow_alert")
			detail := "Heart Warrior melaporkan gejala pra-sinkop."
			if req.Symptoms != "" {
				detail = truncateRunes(req.Symptoms, 200)
			}
			s.notifyInbox(ctx, hw.ProfileID, model.NotificationYellowAlert, "Yellow Alert", detail)
		}
	}
	s.markAlertNotified(ctx, "yellow_alert", alert.ID)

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

// monitoringStoppedDedupeWindow bounds how often one Heart Warrior's
// "monitoring stopped" report reaches the Guardian. The device can report
// the same stop twice (the onDestroy hook and the watchdog both fire);
// 5 minutes collapses those without hiding a genuinely new stop later.
// Product default, not a research variable.
const monitoringStoppedDedupeWindow = 5 * time.Minute

// ReportMonitoringStopped tells the linked Guardian that the Heart Warrior's
// FallGuard foreground service stopped without a logout (FR-26): from that
// moment a fall would go undetected, so the Guardian must know.
//
// The caller is the Heart Warrior's own device; hwUserID comes from the JWT,
// never from the request body, so a device can only report for itself.
//
// Two channels, deliberately independent: the persisted inbox row and the
// FCM push. If the inbox INSERT fails (most likely: migration 017 not
// applied yet, so the CHECK constraint rejects 'monitoring_stopped'), the
// push is STILL sent — losing the bookkeeping row must not also lose the
// safety alert. The failure is logged; it is not returned, because returning
// it would make the device retry and push the Guardian again on every retry
// (the dedupe below relies on that very row).
func (s *EmergencyService) ReportMonitoringStopped(ctx context.Context, hwUserID string) (*model.MonitoringStoppedResult, error) {
	hw, err := s.hwContextByUser(ctx, hwUserID)
	if err != nil {
		return nil, err
	}
	if hw.GuardianID == nil {
		return &model.MonitoringStoppedResult{Reason: "no_guardian"}, nil
	}

	var recent bool
	if err := s.pool.QueryRow(ctx, `
		SELECT EXISTS (
			SELECT 1 FROM guardian_notifications
			WHERE hw_id = $1 AND type = $2 AND created_at > $3
		)`, hw.ProfileID, model.NotificationMonitoringStopped, time.Now().Add(-monitoringStoppedDedupeWindow),
	).Scan(&recent); err != nil {
		return nil, fmt.Errorf("check recent monitoring_stopped: %w", err)
	}
	if recent {
		return &model.MonitoringStoppedResult{Reason: "duplicate"}, nil
	}

	if _, err := s.pool.Exec(ctx, `
		INSERT INTO guardian_notifications (guardian_id, hw_id, type, title, detail)
		VALUES ($1, $2, $3, 'Pemantauan berhenti',
		        'Deteksi jatuh di ponsel Heart Warrior tidak aktif. Minta Heart Warrior membuka aplikasi Valerion kembali.')`,
		*hw.GuardianID, hw.ProfileID, model.NotificationMonitoringStopped,
	); err != nil {
		log.Printf("[emergency] monitoring_stopped inbox insert failed (is migration 017 applied?): %v", err)
	}

	notifyGuardiansBestEffort(ctx, s.notification, []string{*hw.GuardianID}, hw.ProfileID,
		"Pemantauan berhenti",
		hw.FullName+" tidak sedang dipantau. Deteksi jatuh tidak aktif.",
		map[string]string{"type": model.NotificationMonitoringStopped, "hw_id": hw.ProfileID}, "high", "monitoring_stopped")

	return &model.MonitoringStoppedResult{Notified: true}, nil
}

// ReportStatusNotice tells the linked Guardian, calmly, that the Heart Warrior
// logged out or turned location off. Unlike ReportMonitoringStopped (FR-26,
// an alarm: a fall would go undetected) these are "good to know": a normal
// priority push on the info channel, no inbox row, no sound of an alert.
//
// The caller is the Heart Warrior's own device; hwUserID comes from the JWT.
// Duplicates are the device's job to avoid (it reports a logout once, and a
// location-off only on the on->off transition).
func (s *EmergencyService) ReportStatusNotice(ctx context.Context, hwUserID, kind string) (*model.StatusNoticeResult, error) {
	var title, bodySuffix, typ string
	switch kind {
	case model.StatusNoticeLogout:
		title = "Heart Warrior keluar"
		bodySuffix = " keluar dari aplikasi Valerion. Pemantauan jatuh berhenti sampai masuk kembali."
		typ = "hw_logged_out"
	case model.StatusNoticeLocationOff:
		title = "Lokasi dimatikan"
		bodySuffix = " mematikan lokasi di ponselnya. Posisi terakhir yang terlihat mungkin tidak terbaru."
		typ = "hw_location_off"
	default:
		return nil, fmt.Errorf("unknown status notice kind %q", kind)
	}

	hw, err := s.hwContextByUser(ctx, hwUserID)
	if err != nil {
		return nil, err
	}
	if hw.GuardianID == nil {
		return &model.StatusNoticeResult{Reason: "no_guardian"}, nil
	}

	name := hw.FullName
	if name == "" {
		name = "Heart Warrior"
	}
	notifyGuardiansBestEffort(ctx, s.notification, []string{*hw.GuardianID}, hw.ProfileID,
		title, name+bodySuffix,
		map[string]string{"type": typ, "hw_id": hw.ProfileID}, "info", typ)
	return &model.StatusNoticeResult{Notified: true}, nil
}

// RecordFallCancellation logs a fall detection the HW dismissed
// ("SAYA BAIK-BAIK SAJA") before SOS was sent. cancelled_at defaults to
// NOW() in the schema. Ground-truth data for Bab 4 fall-detection
// evaluation — deliberately outside the SOS/emergency pipeline: no alert
// row and no FCM. It IS shown in the Guardian activity timeline as an
// informational item (FR-05/FR-22, GuardianActivityService.GetActivityLog).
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
