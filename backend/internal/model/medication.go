package model

import "time"

// MedAlert domain constants. This module is fully deterministic — zero AI
// (AGENTS.md <medalert>).
const (
	MealBeforeMeal = "before_meal"
	MealAfterMeal  = "after_meal"
	MealWithMeal   = "with_meal"
	MealAnytime    = "anytime"

	AdherenceOnTime = "on_time"
	AdherenceLate   = "late"
	AdherenceMissed = "missed"
)

// MedicationSchedule mirrors medication_schedules. All rows are created by the
// Guardian for their linked HW; the HW has no create/edit UI.
type MedicationSchedule struct {
	ID             string    `json:"id"`
	HeartWarriorID string    `json:"heart_warrior_id"`
	MedicationName string    `json:"medication_name"`
	Dose           string    `json:"dose"`
	Times          []string  `json:"times"` // "HH:MM" 24h local, stored as text[]
	MealTiming     string    `json:"meal_timing"`
	FallRiskLevel  string    `json:"fall_risk_level"`
	DrugClass      *string   `json:"drug_class,omitempty"` // FR-09 free text, encrypted
	CreatedAt      time.Time `json:"created_at"`
}

// TodayDose is one scheduled slot today with its derived status (FR-21, D3).
// It deliberately omits drug_class: the dashboard card shows the medication
// name and dose only, so the field never has to travel through the
// time-sensitive dose pipeline.
type TodayDose struct {
	ScheduleID     string    `json:"schedule_id"`
	MedicationName string    `json:"medication_name"`
	Dose           string    `json:"dose"`
	SlotAt         time.Time `json:"slot_at"`
	Status         string    `json:"status"` // on_time | late | missed | pending
}

// TodayMedicationStatus backs the Guardian dashboard card: all of today's
// slots, sorted by slot time, plus counts for the summary line.
type TodayMedicationStatus struct {
	Date    string         `json:"date"` // YYYY-MM-DD, server-local
	Slots   []TodayDose    `json:"slots"`
	Summary map[string]int `json:"summary"` // taken, late, missed, pending, total
}

type CreateMedicationScheduleRequest struct {
	MedicationName string   `json:"medication_name" binding:"required"`
	Dose           string   `json:"dose" binding:"required"`
	Times          []string `json:"times" binding:"required,min=1,dive,required"`
	MealTiming     string   `json:"meal_timing" binding:"required,oneof=before_meal after_meal with_meal anytime"`
	FallRiskLevel  string   `json:"fall_risk_level" binding:"omitempty,oneof=none low medium high"`
	// FR-09 "golongan": free text, optional. Length is validated in the
	// service by rune count (the column is BYTEA, so SQL cannot enforce it).
	DrugClass *string `json:"drug_class"`
}

// RecordAdherenceRequest confirms one dose. ScheduledFor identifies the slot
// being confirmed; when omitted the service picks the slot nearest to now.
type RecordAdherenceRequest struct {
	ScheduledFor *time.Time `json:"scheduled_for"`
}

type AdherenceRecord struct {
	ID                   string    `json:"id"`
	MedicationScheduleID string    `json:"medication_schedule_id"`
	Status               string    `json:"status"`
	ScheduledFor         time.Time `json:"scheduled_for"`
	RecordedAt           time.Time `json:"recorded_at"`
}

// AdherenceInstruction is the guidance returned for a late confirmation
// (AGENTS.md <medalert> "Late dose logic": >50% of the interval left -> take
// now; <=50% -> skip, warn against doubling).
type AdherenceInstruction struct {
	Action     string `json:"action"` // "take_now" | "skip"
	Message    string `json:"message"`
	NextDoseAt string `json:"next_dose_at"` // "HH:MM", empty if none left today
}

// AdherenceReport is the date x medication grid (table, not chart), available
// to both roles and exportable for a doctor.
type AdherenceReport struct {
	From        string                       `json:"from"` // YYYY-MM-DD
	To          string                       `json:"to"`   // YYYY-MM-DD
	Medications []string                     `json:"medications"`
	Rows        map[string]map[string]string `json:"rows"` // date -> medName -> status
}
