package model

import "time"

// ActivityItem is one entry in the Guardian's unified Aktivitas timeline —
// merged from emergency_alerts, yellow_alert_logs, and
// medication_adherence_records.
type ActivityItem struct {
	Type      string    `json:"type"`
	Title     string    `json:"title"`
	Detail    string    `json:"detail"`
	Timestamp time.Time `json:"timestamp"`
}
