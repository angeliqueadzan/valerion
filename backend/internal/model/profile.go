package model

import "time"

// HeartWarriorProfile mirrors heart_warrior_profiles. guardian_id is a FK to
// users(id) (migration 003) — one HW has at most one Guardian. The health
// fields (age, primary_diagnosis, home_address) are filled by the Guardian
// after pairing (migration 005).
type HeartWarriorProfile struct {
	ID               string     `json:"id"`
	UserID           string     `json:"user_id"`
	FullName         string     `json:"full_name"`
	GuardianID       *string    `json:"guardian_id,omitempty"`
	PairingCode      *string    `json:"pairing_code,omitempty"`
	PairedAt         *time.Time `json:"paired_at,omitempty"`
	Age              *int       `json:"age,omitempty"`
	PrimaryDiagnosis *string    `json:"primary_diagnosis,omitempty"`
	HomeAddress      *string    `json:"home_address,omitempty"`
	Comorbidities    []string   `json:"comorbidities"`
	Allergies        []string   `json:"allergies"`
	CreatedAt        time.Time  `json:"created_at"`
}

// GuardianProfile mirrors guardian_profiles.
type GuardianProfile struct {
	ID        string    `json:"id"`
	UserID    string    `json:"user_id"`
	FullName  string    `json:"full_name"`
	CreatedAt time.Time `json:"created_at"`
}

type CreateHeartWarriorProfileRequest struct {
	FullName string `json:"full_name" binding:"required"`
}

type CreateGuardianProfileRequest struct {
	FullName string `json:"full_name" binding:"required"`
}

// UpdateHeartWarriorProfileRequest is the Guardian-filled health data form
// shown immediately after pairing (see AGENTS.md <pairing> step 6).
// FullName carries the HW's real name and replaces the phone-number
// placeholder written at role-select time.
// Comorbidities/Allergies are full-replace, not pointers: the Flutter form
// always sends its complete current list on every submit (never a partial
// diff), so an empty list genuinely means "cleared", unlike FullName/Age/
// PrimaryDiagnosis/HomeAddress where "not provided" must leave the stored
// value untouched (COALESCE in profile_service.go).
type UpdateHeartWarriorProfileRequest struct {
	FullName         *string  `json:"full_name"`
	Age              *int     `json:"age" binding:"omitempty,min=1,max=130"`
	PrimaryDiagnosis *string  `json:"primary_diagnosis"`
	HomeAddress      *string  `json:"home_address"`
	Comorbidities    []string `json:"comorbidities"`
	Allergies        []string `json:"allergies"`
}

// PairingStatus is returned by GET /pairing/status. The Flutter clients read
// `paired` (both roles) and `full_name` (Guardian dashboard header).
type PairingStatus struct {
	Paired   bool    `json:"paired"`
	FullName *string `json:"full_name,omitempty"`
	Code     *string `json:"code,omitempty"`
}
