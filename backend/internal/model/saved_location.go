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
	Latitude  float64 `json:"latitude" binding:"required"`
	Longitude float64 `json:"longitude" binding:"required"`
}

type HWLocation struct {
	Latitude  float64   `json:"latitude"`
	Longitude float64   `json:"longitude"`
	UpdatedAt time.Time `json:"updated_at"`
}
