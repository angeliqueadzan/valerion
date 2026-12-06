package service

import (
	"context"
	"errors"
	"fmt"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var ErrHomeAlreadyExists = errors.New("a home location is already saved for this heart warrior")

type SavedLocationService struct {
	pool      *pgxpool.Pool
	geocoding *GeocodingService
}

func NewSavedLocationService(pool *pgxpool.Pool, geocoding *GeocodingService) *SavedLocationService {
	return &SavedLocationService{pool: pool, geocoding: geocoding}
}

// resolveLinkedHWUserID validates that heartWarriorID (a
// heart_warrior_profiles.id) is linked to guardianUserID, and resolves it to
// the HW's users.id — hw_locations/saved_locations key off the HW's users.id,
// not heart_warrior_profiles.id. A Guardian may have up to
// MaxHeartWarriorsPerGuardian linked HWs, so heartWarriorID must always be
// supplied and checked; it is never inferred.
func (s *SavedLocationService) resolveLinkedHWUserID(ctx context.Context, guardianUserID, heartWarriorID string) (string, error) {
	if heartWarriorID == "" {
		return "", errors.New("heart_warrior_id wajib diisi")
	}
	var hwUserID string
	err := s.pool.QueryRow(ctx,
		`SELECT user_id FROM heart_warrior_profiles WHERE id = $1 AND guardian_id = $2`,
		heartWarriorID, guardianUserID,
	).Scan(&hwUserID)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrNotLinkedToGuardian
	}
	if err != nil {
		return "", fmt.Errorf("resolve linked heart warrior: %w", err)
	}
	return hwUserID, nil
}

// GetForGuardian lists saved locations for one HW linked to guardianUserID.
func (s *SavedLocationService) GetForGuardian(ctx context.Context, guardianUserID, heartWarriorID string) ([]model.SavedLocation, error) {
	hwUserID, err := s.resolveLinkedHWUserID(ctx, guardianUserID, heartWarriorID)
	if err != nil {
		return nil, err
	}
	return s.getByHW(ctx, hwUserID)
}

func (s *SavedLocationService) GetForHeartWarrior(ctx context.Context, hwUserID string) ([]model.SavedLocation, error) {
	return s.getByHW(ctx, hwUserID)
}

func (s *SavedLocationService) getByHW(ctx context.Context, hwUserID string) ([]model.SavedLocation, error) {
	rows, err := s.pool.Query(ctx,
		`SELECT id, hw_id, name, category, latitude, longitude, created_by_guardian_id, created_at
		 FROM saved_locations WHERE hw_id = $1 ORDER BY category, created_at`, hwUserID,
	)
	if err != nil {
		return nil, fmt.Errorf("query saved locations: %w", err)
	}
	defer rows.Close()

	locations := []model.SavedLocation{}
	for rows.Next() {
		var l model.SavedLocation
		if err := rows.Scan(&l.ID, &l.HwID, &l.Name, &l.Category, &l.Latitude, &l.Longitude, &l.CreatedByGuardianID, &l.CreatedAt); err != nil {
			return nil, fmt.Errorf("scan saved location: %w", err)
		}
		locations = append(locations, l)
	}
	return locations, nil
}

func (s *SavedLocationService) Create(ctx context.Context, guardianUserID, heartWarriorID string, req *model.CreateSavedLocationRequest) (*model.SavedLocation, error) {
	hwUserID, err := s.resolveLinkedHWUserID(ctx, guardianUserID, heartWarriorID)
	if err != nil {
		return nil, err
	}

	if req.Category == "home" {
		var exists bool
		err := s.pool.QueryRow(ctx,
			`SELECT EXISTS(SELECT 1 FROM saved_locations WHERE hw_id = $1 AND category = 'home')`, hwUserID,
		).Scan(&exists)
		if err != nil {
			return nil, fmt.Errorf("check existing home location: %w", err)
		}
		if exists {
			return nil, ErrHomeAlreadyExists
		}
	}

	var l model.SavedLocation
	err = s.pool.QueryRow(ctx,
		`INSERT INTO saved_locations (hw_id, name, category, latitude, longitude, created_by_guardian_id)
		 VALUES ($1, $2, $3, $4, $5, $6)
		 RETURNING id, hw_id, name, category, latitude, longitude, created_by_guardian_id, created_at`,
		hwUserID, req.Name, req.Category, req.Latitude, req.Longitude, guardianUserID,
	).Scan(&l.ID, &l.HwID, &l.Name, &l.Category, &l.Latitude, &l.Longitude, &l.CreatedByGuardianID, &l.CreatedAt)
	if err != nil {
		return nil, fmt.Errorf("insert saved location: %w", err)
	}
	return &l, nil
}

func (s *SavedLocationService) Delete(ctx context.Context, guardianUserID, heartWarriorID, locationID string) error {
	hwUserID, err := s.resolveLinkedHWUserID(ctx, guardianUserID, heartWarriorID)
	if err != nil {
		return err
	}

	tag, err := s.pool.Exec(ctx,
		`DELETE FROM saved_locations WHERE id = $1 AND hw_id = $2`, locationID, hwUserID,
	)
	if err != nil {
		return fmt.Errorf("delete saved location: %w", err)
	}
	if tag.RowsAffected() == 0 {
		return errors.New("location not found")
	}
	return nil
}

// UpsertHWLocation records the HW's own latest GPS position (hw_locations
// keeps exactly one row per HW, keyed by users.id). Called by the HW app /
// native FallGuardService — hwUserID comes from the JWT context, never from
// the request body.
//
// batteryLevel is optional: nil keeps the previously stored value (COALESCE),
// so a client that does not send it never erases a known battery with NULL.
func (s *SavedLocationService) UpsertHWLocation(ctx context.Context, hwUserID string, latitude, longitude float64, batteryLevel *int) (*model.HWLocation, error) {
	var loc model.HWLocation
	err := s.pool.QueryRow(ctx, `
		INSERT INTO hw_locations (hw_id, latitude, longitude, battery_level, updated_at)
		VALUES ($1, $2, $3, $4, NOW())
		ON CONFLICT (hw_id) DO UPDATE SET
			latitude = EXCLUDED.latitude,
			longitude = EXCLUDED.longitude,
			battery_level = COALESCE(EXCLUDED.battery_level, hw_locations.battery_level),
			updated_at = NOW()
		RETURNING latitude, longitude, battery_level, updated_at`,
		hwUserID, latitude, longitude, batteryLevel,
	).Scan(&loc.Latitude, &loc.Longitude, &loc.BatteryLevel, &loc.UpdatedAt)
	if err != nil {
		return nil, fmt.Errorf("upsert hw location: %w", err)
	}
	return &loc, nil
}

// UpdateHWBattery refreshes only battery_level. updated_at is deliberately
// left alone: it is the position's age on the Guardian map, and a battery
// reading says nothing about where the HW is. Returns false when the HW has
// no location row yet (nothing to attach the battery to).
func (s *SavedLocationService) UpdateHWBattery(ctx context.Context, hwUserID string, batteryLevel int) (bool, error) {
	tag, err := s.pool.Exec(ctx,
		`UPDATE hw_locations SET battery_level = $2 WHERE hw_id = $1`,
		hwUserID, batteryLevel)
	if err != nil {
		return false, fmt.Errorf("update hw battery: %w", err)
	}
	return tag.RowsAffected() > 0, nil
}

// GetLatestHWLocation returns the latest known GPS position of one HW linked
// to guardianUserID.
func (s *SavedLocationService) GetLatestHWLocation(ctx context.Context, guardianUserID, heartWarriorID string) (*model.HWLocation, error) {
	hwUserID, err := s.resolveLinkedHWUserID(ctx, guardianUserID, heartWarriorID)
	if err != nil {
		return nil, err
	}

	var loc model.HWLocation
	err = s.pool.QueryRow(ctx,
		`SELECT latitude, longitude, battery_level, updated_at FROM hw_locations WHERE hw_id = $1`, hwUserID,
	).Scan(&loc.Latitude, &loc.Longitude, &loc.BatteryLevel, &loc.UpdatedAt)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, nil
		}
		return nil, fmt.Errorf("query hw location: %w", err)
	}

	// Best-effort enrichment: reverse geocoding failing (or being
	// unconfigured) must never fail this read — the Guardian dashboard
	// already has a coordinate fallback for a nil Address.
	if s.geocoding != nil {
		if address := s.geocoding.ReverseGeocode(ctx, loc.Latitude, loc.Longitude); address != "" {
			loc.Address = &address
		}
	}

	return &loc, nil
}

// ReverseGeocode converts (lat, lng) into a human-readable street address
// using the configured GeocodingService, returning "" when unavailable.
func (s *SavedLocationService) ReverseGeocode(ctx context.Context, lat, lng float64) string {
	if s.geocoding == nil {
		return ""
	}
	return s.geocoding.ReverseGeocode(ctx, lat, lng)
}
