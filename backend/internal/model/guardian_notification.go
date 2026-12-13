package model

import "time"

// Guardian inbox notification types — the closed set allowed by the CHECK
// constraint on guardian_notifications.type. The first four date from
// migration 006; "bantuan" and "monitoring_stopped" need migration 017.
const (
	NotificationSOS               = "sos"
	NotificationYellowAlert       = "yellow_alert"
	NotificationMissedDose        = "missed_dose"
	NotificationLowBattery        = "low_battery"
	NotificationBantuan           = "bantuan"
	NotificationMonitoringStopped = "monitoring_stopped"
)

// MonitoringStoppedResult tells the reporting device what happened to its
// "FallGuard monitoring stopped" report (FR-26).
const (
	// StatusNoticeLogout: the Heart Warrior logged out on purpose.
	StatusNoticeLogout = "logout"
	// StatusNoticeLocationOff: location was switched off on the HW's phone.
	StatusNoticeLocationOff = "location_off"
)

// StatusNoticeRequest is the body of POST /emergency/status-notice. The
// reporter's identity is the JWT, never the body.
type StatusNoticeRequest struct {
	Kind string `json:"kind" binding:"required,oneof=logout location_off"`
}

// StatusNoticeResult tells the device whether the Guardian was told. These are
// calm, informational pushes only: no inbox row, no alarm.
type StatusNoticeResult struct {
	Notified bool `json:"notified"`
	// Reason is "no_guardian" when there is nobody to tell.
	Reason string `json:"reason,omitempty"`
}

type MonitoringStoppedResult struct {
	// Notified is true when this call alerted the Guardian. It is false when
	// the Heart Warrior has no Guardian yet, or when an identical report was
	// already recorded within the dedupe window.
	Notified bool `json:"notified"`
	// Reason is empty when Notified is true; otherwise "no_guardian" or
	// "duplicate".
	Reason string `json:"reason,omitempty"`
}

type GuardianNotification struct {
	ID        string     `json:"id"`
	HWID      string     `json:"hw_id,omitempty"`
	HWName    string     `json:"hw_name,omitempty"`
	Type      string     `json:"type"`
	Title     string     `json:"title"`
	Detail    string     `json:"detail,omitempty"`
	CreatedAt time.Time  `json:"created_at"`
	ReadAt    *time.Time `json:"read_at,omitempty"`
}

// DerivedMissedDose is a dose slot whose grace window elapsed with no
// confirmation. It is derived at read time (decision D3), never stored, so it
// cannot be marked read and does not count toward the unread badge.
type DerivedMissedDose struct {
	ScheduleID     string    `json:"schedule_id"`
	HeartWarriorID string    `json:"heart_warrior_id"`
	HWName         string    `json:"hw_name,omitempty"`
	MedicationName string    `json:"medication_name"`
	SlotAt         time.Time `json:"slot_at"`
}

// GuardianNotificationFeed is the Guardian inbox response. Data holds real
// stored events; Derived holds the "needs attention" doses. UnreadCount counts
// only Data, so the badge can reach zero even when a dose was missed.
type GuardianNotificationFeed struct {
	Data        []GuardianNotification `json:"data"`
	Derived     []DerivedMissedDose    `json:"derived"`
	UnreadCount int                    `json:"unread_count"`
}
