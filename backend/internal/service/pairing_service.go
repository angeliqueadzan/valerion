package service

import (
	"context"
	"crypto/rand"
	"errors"
	"math/big"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/angelique/valerion-backend/internal/model"
)

// pairingCodeAlphabet excludes ambiguous characters (0/O, 1/I) so the code
// is easy to read aloud and re-type by hand.
const pairingCodeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

type PairingService struct {
	pool                *pgxpool.Pool
	notificationService *NotificationService
}

func NewPairingService(pool *pgxpool.Pool, notificationService *NotificationService) *PairingService {
	return &PairingService{pool: pool, notificationService: notificationService}
}

// GetOrCreateMyCode returns the calling HW's current unused pairing code,
// generating one if none exists yet. Returns an error if the HW is already
// paired — a paired HW cannot generate a new code.
func (s *PairingService) GetOrCreateMyCode(ctx context.Context, heartWarriorUserID string) (*model.PairingCodeResponse, error) {
	var hwID string
	var guardianID, existingCode *string
	err := s.pool.QueryRow(ctx,
		`SELECT id, guardian_id, pairing_code FROM heart_warrior_profiles WHERE user_id = $1`, heartWarriorUserID,
	).Scan(&hwID, &guardianID, &existingCode)
	if err != nil {
		return nil, errors.New("heart warrior profile not found")
	}
	if guardianID != nil {
		return nil, errors.New("already paired with a guardian")
	}
	if existingCode != nil && *existingCode != "" {
		return &model.PairingCodeResponse{Code: *existingCode}, nil
	}

	code, err := generateAlphanumericCode(6)
	if err != nil {
		return nil, err
	}

	_, err = s.pool.Exec(ctx,
		`UPDATE heart_warrior_profiles SET pairing_code = $1 WHERE id = $2`,
		code, hwID,
	)
	if err != nil {
		return nil, err
	}

	return &model.PairingCodeResponse{Code: code}, nil
}

// LinkGuardian claims the HW owning the given unused pairing code for the
// calling Guardian, notifies the HW, and returns the HW's profile so the
// Guardian app can navigate straight to the health data form.
func (s *PairingService) LinkGuardian(ctx context.Context, guardianUserID, code string) (*model.HeartWarriorProfileLink, error) {
	var guardianName string
	err := s.pool.QueryRow(ctx,
		`SELECT full_name FROM guardian_profiles WHERE user_id = $1`, guardianUserID,
	).Scan(&guardianName)
	if err != nil {
		return nil, errors.New("guardian profile not found")
	}

	var link model.HeartWarriorProfileLink
	err = s.pool.QueryRow(ctx,
		`UPDATE heart_warrior_profiles
		 SET guardian_id = $1, paired_at = NOW()
		 WHERE pairing_code = $2 AND guardian_id IS NULL
		 RETURNING id, user_id, full_name, guardian_id, paired_at`,
		guardianUserID, code,
	).Scan(&link.HeartWarriorID, &link.HeartWarriorUserID, &link.FullName, &link.GuardianID, &link.PairedAt)

	if errors.Is(err, pgx.ErrNoRows) {
		return nil, errors.New("Kode tidak valid")
	}
	if err != nil {
		return nil, err
	}

	go s.notificationService.SendToUsers(context.Background(), []string{link.HeartWarriorUserID},
		"Guardian Terhubung", "Guardian "+guardianName+" telah terhubung ke akun Anda",
		map[string]string{"type": "guardian_linked"}, "high")

	return &link, nil
}

func generateAlphanumericCode(length int) (string, error) {
	code := make([]byte, length)
	alphabetLen := big.NewInt(int64(len(pairingCodeAlphabet)))
	for i := range code {
		n, err := rand.Int(rand.Reader, alphabetLen)
		if err != nil {
			return "", err
		}
		code[i] = pairingCodeAlphabet[n.Int64()]
	}
	return string(code), nil
}
