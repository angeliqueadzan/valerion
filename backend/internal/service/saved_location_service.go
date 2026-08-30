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
	pool *pgxpool.Pool
}

func NewSavedLocationService(pool *pgxpool.Pool) *SavedLocationService {
	return &SavedLocationService{pool: pool}
}

// linkedHWUserID resolves the users.id of the HW linked to this Guardian.
// heart_warrior_profiles.guardian_id points at the Guardian's users.id, and
// hw_locations/saved_locations key off the HW's users.id (not
// heart_warrior_profiles.id), so this returns user_id, not profiles.id.
func (s *SavedLocationService) linkedHWUserID(ctx context.Context, guardianUserID string) (string, error) {
	var hwUserID string
	err := s.pool.QueryRow(ctx,
		`SELECT user_id FROM heart_warrior_profiles WHERE guardian_id = $1`, guardianUserID,
	).Scan(&hwUserID)
	if err != nil {
		return "", fmt.Errorf("no linked heart warrior found: %w", err)
	}
	return hwUserID, nil
}

func (s *SavedLocationService) GetForGuardian(ctx context.Context, guardianUserID string) ([]model.SavedLocation, error) {
	hwUserID, err := s.linkedHWUserID(ctx, guardianUserID)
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

func (s *SavedLocationService) Create(ctx context.Context, guardianUserID string, req *model.CreateSavedLocationRequest) (*model.SavedLocation, error) {
	hwUserID, err := s.linkedHWUserID(ctx, guardianUserID)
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

func (s *SavedLocationService) Delete(ctx context.Context, guardianUserID, locationID string) error {
	hwUserID, err := s.linkedHWUserID(ctx, guardianUserID)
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

// GetLatestHWLocation returns the linked HW's latest known GPS position.
func (s *SavedLocationService) GetLatestHWLocation(ctx context.Context, guardianUserID string) (*model.HWLocation, error) {
	hwUserID, err := s.linkedHWUserID(ctx, guardianUserID)
	if err != nil {
		return nil, err
	}

	var loc model.HWLocation
	err = s.pool.QueryRow(ctx,
		`SELECT latitude, longitude, updated_at FROM hw_locations WHERE hw_id = $1`, hwUserID,
	).Scan(&loc.Latitude, &loc.Longitude, &loc.UpdatedAt)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, nil
		}
		return nil, fmt.Errorf("query hw location: %w", err)
	}
	return &loc, nil
}
