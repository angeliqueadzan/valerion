package model

import "time"

// ActivityItem is one entry in the Guardian's unified Aktivitas timeline —
// merged from emergency_alerts, yellow_alert_logs, and
// medication_adherence_records. ID is the source row id (for derived
// medication events: the schedule id) — item 3's deterministic sort breaks
// same-timestamp ties by type, then by this id, so the timeline cannot
// reorder between two calls.
type ActivityItem struct {
	ID           string    `json:"id,omitempty"`
	Type         string    `json:"type"`
	Title        string    `json:"title"`
	Detail       string    `json:"detail"`
	Status       string    `json:"status,omitempty"`
	BatteryLevel *int      `json:"battery_level,omitempty"`
	Latitude     *float64  `json:"latitude,omitempty"`
	Longitude    *float64  `json:"longitude,omitempty"`
	Timestamp    time.Time `json:"timestamp"`
}
