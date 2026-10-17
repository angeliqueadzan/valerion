package model

import "time"

type PairingCodeResponse struct {
	Code      string    `json:"code"`
	ExpiresAt time.Time `json:"expires_at"`
}

type LinkPairingRequest struct {
	Code string `json:"code" binding:"required"`
}

type HeartWarriorProfileLink struct {
	HeartWarriorID     string    `json:"heart_warrior_id"`
	HeartWarriorUserID string    `json:"heart_warrior_user_id"`
	FullName           string    `json:"full_name"`
	GuardianID         string    `json:"guardian_id"`
	PairedAt           time.Time `json:"paired_at"`
}

// HeartWarriorSummary is one row of a Guardian's linked-HW list
// (GET /guardian/heart-warriors) — enough to populate a picker without
// pulling the full health-data profile.
type HeartWarriorSummary struct {
	HeartWarriorID string    `json:"heart_warrior_id"`
	FullName       string    `json:"full_name"`
	PairedAt       time.Time `json:"paired_at"`
}
