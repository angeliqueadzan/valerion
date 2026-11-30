package model

import "time"

type SavedLocation struct {
	ID                  string    `json:"id"`
	HwID                string    `json:"hw_id"`
	Name                string    `json:"name"`
	Category            string    `json:"category"`
	Latitude            float64   `json:"latitude"`
	Longitude           float64   `json:"longitude"`
	CreatedByGuardianID string    `json:"created_by_guardian_id"`
	CreatedAt           time.Time `json:"created_at"`
}

type CreateSavedLocationRequest struct {
	Name      string  `json:"name" binding:"required"`
	Category  string  `json:"category" binding:"required,oneof=home office hospital custom"`
	Latitude  float64 `json:"latitude" binding:"required,min=-90,max=90"`
	Longitude float64 `json:"longitude" binding:"required,min=-180,max=180"`
}

// HWLocation is the latest position plus battery of one HW. BatteryLevel is
// nil when the HW has never reported one (distinct from a real 0%). Address
// is nil whenever reverse geocoding is unavailable (no key, API error, no
// result) — the Guardian app must fall back to showing Latitude/Longitude
// directly, never block on Address being present.
type HWLocation struct {
	Latitude     float64   `json:"latitude"`
	Longitude    float64   `json:"longitude"`
	BatteryLevel *int      `json:"battery_level"`
	Address      *string   `json:"address,omitempty"`
	UpdatedAt    time.Time `json:"updated_at"`
}

// UpdateHWLocationRequest is the body the HW app (and the native
// FallGuardService) PATCHes with the latest GPS position. Same field
// names the Android service already sends: {"latitude","longitude"}.
// battery_level is optional so older clients keep working; when omitted the
// stored value is left untouched.
// UpdateHWBatteryRequest is the battery-only body for PATCH
// /heart-warrior/battery: sent when the latest GPS fix was too coarse to
// replace the stored position, so the battery still refreshes without
// making an old position look fresh.
type UpdateHWBatteryRequest struct {
	BatteryLevel *int `json:"battery_level" binding:"required,min=0,max=100"`
}

type UpdateHWLocationRequest struct {
	Latitude     float64 `json:"latitude" binding:"required"`
	Longitude    float64 `json:"longitude" binding:"required"`
	BatteryLevel *int    `json:"battery_level" binding:"omitempty,min=0,max=100"`
}
