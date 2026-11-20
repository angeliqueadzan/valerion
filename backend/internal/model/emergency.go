package model

import "time"

// Alert levels and the alert_type values written by the SOS / fall / voice
// paths. guardian_activity_service (recovered) filters on the alert_type set
// {sos_manual, sos_auto_voice, fall_detected}.
const (
	AlertLevelRed    = "red"
	AlertLevelYellow = "yellow"

	AlertTypeSOSManual    = "sos_manual"
	AlertTypeSOSAutoVoice = "sos_auto_voice"
	AlertTypeFallDetected = "fall_detected"
	AlertTypeYellow       = "yellow_alert"

	AlertStatusActive       = "active"
	AlertStatusAcknowledged = "acknowledged"
	AlertStatusResolved     = "resolved"
)

// EmergencyAlert is one row of emergency_alerts. Both Red (SOS/fall) and Yellow
// alerts live in this table, distinguished by AlertLevel. Latitude/Longitude
// are nullable: a GPS-less SOS (see SOSRequest) is stored as NULL, never a
// (0,0) placeholder that would misrepresent the patient's position.
type EmergencyAlert struct {
	ID              string    `json:"id"`
	HeartWarriorID  string    `json:"heart_warrior_id"`
	AlertType       string    `json:"alert_type"`
	AlertLevel      string    `json:"alert_level"`
	Latitude        *float64  `json:"latitude"`
	Longitude       *float64  `json:"longitude"`
	Status          string    `json:"status"`
	SymptomReported string    `json:"symptom_reported,omitempty"`
	BatteryLevel    int       `json:"battery_level,omitempty"`
	CreatedAt       time.Time `json:"created_at"`
	// Duplicate marks a response that resolved to an existing row for the
	// same (heart_warrior_id, client_event_id) — the client's retry was
	// absorbed. Whether the Guardian was notified again depends on the
	// row's notified_at: NULL means the first delivery never completed and
	// the duplicate RE-dispatched (safety bias); set means the duplicate is
	// fully suppressed. Set only on the POST response, never in the feed.
	Duplicate bool `json:"duplicate,omitempty"`
}

// SOSRequest is the Red Alert payload. The client sends its own battery/name so
// the FCM payload is complete even if the server-side profile lookup lags; see
// AGENTS.md <sos-flow>.
//
// Latitude/Longitude are nullable, NOT required: rejecting the whole SOS
// because GPS hasn't fixed yet would be worse than an alert without a
// location — the audit's Opsi B (reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md,
// item B3). When present they are validated as real coordinates (so a client
// bug can't silently store (0,0) as if it were real); when absent the alert
// is still recorded and pushed, just without a location.
type SOSRequest struct {
	Latitude       *float64 `json:"latitude" binding:"omitempty,min=-90,max=90"`
	Longitude      *float64 `json:"longitude" binding:"omitempty,min=-180,max=180"`
	AccuracyMeters *float64 `json:"accuracy_meters"`
	BatteryLevel   int      `json:"battery_level"`
	PatientName    string   `json:"patient_name"`
	// Source distinguishes a manual in-app / notification SOS from the Vale
	// Voice DARURAT auto-trigger. Defaults to sos_manual.
	Source string `json:"source" binding:"omitempty,oneof=sos_manual sos_auto_voice fall_detected"`

	// IsTest marks an evaluation-harness trial (Bab 4). Accepted only for the
	// user IDs in TEST_SOS_USER_IDS: a test SOS writes fall_events_test and
	// sends no FCM, so it can never wake a real Guardian. Never honoured by
	// default — an open test path would silently disable the safety alert.
	IsTest     bool   `json:"is_test"`
	TrialLabel string `json:"trial_label"`

	// ClientEventID is generated ONCE per logical alert and reused across
	// every retry (timeout retry, refresh retry, offline-queue flush). It is
	// the S-4 dedupe key: (heart_warrior_id, client_event_id) has a partial
	// unique index, so a retry after a network timeout cannot create a second
	// alert or double-push the Guardian. Empty = legacy client, no dedupe.
	// Capped at 128 chars by binding; longer is a client bug that fails loudly.
	ClientEventID string `json:"client_event_id" binding:"omitempty,max=128"`
}

// YellowAlertRequest is the preventive-tier payload (AGENTS.md <yellow-alert>).
// Latitude/Longitude nullable — same B3/Opsi B rationale as SOSRequest.
//
// NOTE / FLAG FOR OWNER: the spec says Yellow Alert is voice-confirmation only,
// with "no dedicated Yellow Alert button". The recovered Flutter code
// (emergency_provider.dart) still sends trigger_source="button", and the v1
// audit flagged this contradiction as unresolved ("besar effort"). This struct
// accepts both values to stay compatible with the recovered client; resolving
// the design contradiction is a separate task.
type YellowAlertRequest struct {
	Latitude      *float64 `json:"latitude" binding:"omitempty,min=-90,max=90"`
	Longitude     *float64 `json:"longitude" binding:"omitempty,min=-180,max=180"`
	TriggerSource string   `json:"trigger_source" binding:"omitempty,oneof=button voice"`
	Symptoms      string   `json:"symptoms"`

	// ClientEventID — same dedupe contract as SOSRequest.ClientEventID.
	ClientEventID string `json:"client_event_id" binding:"omitempty,max=128"`
}

type UpdateAlertStatusRequest struct {
	Status string `json:"status" binding:"required,oneof=active acknowledged resolved"`
}

type RegisterFCMTokenRequest struct {
	Token string `json:"token" binding:"required"`
}

// FallCancellationRequest is the body HW sends when dismissing a fall
// countdown ("SAYA BAIK-BAIK SAJA"). detected_at is the impact timestamp
// the client recorded when the suspicion window opened.
type FallCancellationRequest struct {
	DetectedAt time.Time `json:"detected_at" binding:"required"`
}

// FallCancellation is one row of fall_cancellations — ground-truth data
// for Bab 4 fall-detection evaluation (dismissed detections), also shown in
// the Guardian activity timeline as an informational item (FR-05/FR-22).
type FallCancellation struct {
	ID             string    `json:"id"`
	HeartWarriorID string    `json:"heart_warrior_id"`
	DetectedAt     time.Time `json:"detected_at"`
	CancelledAt    time.Time `json:"cancelled_at"`
}
