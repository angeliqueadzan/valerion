package model

import "time"

type PairingCodeResponse struct {
	Code string `json:"code"`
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
