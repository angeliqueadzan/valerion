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
// alerts live in this table, distinguished by AlertLevel.
type EmergencyAlert struct {
	ID              string    `json:"id"`
	HeartWarriorID  string    `json:"heart_warrior_id"`
	AlertType       string    `json:"alert_type"`
	AlertLevel      string    `json:"alert_level"`
	Latitude        float64   `json:"latitude"`
	Longitude       float64   `json:"longitude"`
	Status          string    `json:"status"`
	SymptomReported string    `json:"symptom_reported,omitempty"`
	BatteryLevel    int       `json:"battery_level,omitempty"`
	CreatedAt       time.Time `json:"created_at"`
}

// SOSRequest is the Red Alert payload. The client sends its own battery/name so
// the FCM payload is complete even if the server-side profile lookup lags; see
// AGENTS.md <sos-flow>.
type SOSRequest struct {
	Latitude       float64  `json:"latitude"`
	Longitude      float64  `json:"longitude"`
	AccuracyMeters *float64 `json:"accuracy_meters"`
	BatteryLevel   int      `json:"battery_level"`
	PatientName    string   `json:"patient_name"`
	// Source distinguishes a manual in-app / notification SOS from the Vale
	// Voice DARURAT auto-trigger. Defaults to sos_manual.
	Source string `json:"source" binding:"omitempty,oneof=sos_manual sos_auto_voice fall_detected"`
}

// YellowAlertRequest is the preventive-tier payload (AGENTS.md <yellow-alert>).
//
// NOTE / FLAG FOR OWNER: the spec says Yellow Alert is voice-confirmation only,
// with "no dedicated Yellow Alert button". The recovered Flutter code
// (emergency_provider.dart) still sends trigger_source="button", and the v1
// audit flagged this contradiction as unresolved ("besar effort"). This struct
// accepts both values to stay compatible with the recovered client; resolving
// the design contradiction is a separate task.
type YellowAlertRequest struct {
	Latitude      float64 `json:"latitude"`
	Longitude     float64 `json:"longitude"`
	TriggerSource string  `json:"trigger_source" binding:"omitempty,oneof=button voice"`
	Symptoms      string  `json:"symptoms"`
}

type UpdateAlertStatusRequest struct {
	Status string `json:"status" binding:"required,oneof=active acknowledged resolved"`
}

type RegisterFCMTokenRequest struct {
	Token string `json:"token" binding:"required"`
}
