package service

import (
	"context"
	"crypto/rand"
	"errors"
	"math/big"
	"time"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// pairingCodeAlphabet excludes ambiguous characters (0/O, 1/I) so the code
// is easy to read aloud and re-type by hand.
const pairingCodeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

// MaxHeartWarriorsPerGuardian caps how many Heart Warriors one Guardian can
// monitor at once.
const MaxHeartWarriorsPerGuardian = 3

// PairingCodeTTL bounds how long a generated pairing code stays redeemable
// (D4, CLAUDE.md section 12). 15 minutes is a product default sized for
// "HW generates code, reads it aloud, Guardian types it in the same
// sitting" — not a tuned experimental variable. Adjust with Izuku if the
// real pairing flow needs a longer window.
const PairingCodeTTL = 15 * time.Minute

type PairingService struct {
	pool                *pgxpool.Pool
	notificationService alertDispatcher
}

func NewPairingService(pool *pgxpool.Pool, notificationService alertDispatcher) *PairingService {
	return &PairingService{pool: pool, notificationService: notificationService}
}

// GetOrCreateMyCode returns the calling HW's current unused pairing code,
// generating one if none exists yet. Returns an error if the HW is already
// paired — a paired HW cannot generate a new code.
func (s *PairingService) GetOrCreateMyCode(ctx context.Context, heartWarriorUserID string) (*model.PairingCodeResponse, error) {
	var hwID string
	var guardianID, existingCode *string
	var existingExpiry *time.Time
	err := s.pool.QueryRow(ctx,
		`SELECT id, guardian_id, pairing_code, pairing_code_expires_at FROM heart_warrior_profiles WHERE user_id = $1`, heartWarriorUserID,
	).Scan(&hwID, &guardianID, &existingCode, &existingExpiry)
	if err != nil {
		return nil, errors.New("heart warrior profile not found")
	}
	if guardianID != nil {
		return nil, errors.New("already paired with a guardian")
	}
	if existingCode != nil && *existingCode != "" && existingExpiry != nil && existingExpiry.After(time.Now()) {
		return &model.PairingCodeResponse{Code: *existingCode, ExpiresAt: *existingExpiry}, nil
	}

	code, err := generateAlphanumericCode(6)
	if err != nil {
		return nil, err
	}
	expiresAt := time.Now().Add(PairingCodeTTL)

	_, err = s.pool.Exec(ctx,
		`UPDATE heart_warrior_profiles SET pairing_code = $1, pairing_code_expires_at = $2 WHERE id = $3`,
		code, expiresAt, hwID,
	)
	if err != nil {
		return nil, err
	}

	return &model.PairingCodeResponse{Code: code, ExpiresAt: expiresAt}, nil
}

// LinkGuardian claims the HW owning the given unused pairing code for the
// calling Guardian, notifies the HW, and returns the HW's profile so the
// Guardian app can navigate straight to the health data form.
//
// Runs inside a transaction that locks the Guardian's own profile row first
// (SELECT ... FOR UPDATE) so two concurrent redeems from the same Guardian
// serialize on the MaxHeartWarriorsPerGuardian count check instead of both
// reading it as "under the cap" and both succeeding.
func (s *PairingService) LinkGuardian(ctx context.Context, guardianUserID, code string) (*model.HeartWarriorProfileLink, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback(ctx)

	var guardianName string
	err = tx.QueryRow(ctx,
		`SELECT full_name FROM guardian_profiles WHERE user_id = $1 FOR UPDATE`, guardianUserID,
	).Scan(&guardianName)
	if err != nil {
		return nil, errors.New("guardian profile not found")
	}

	var linkedCount int
	err = tx.QueryRow(ctx,
		`SELECT COUNT(*) FROM heart_warrior_profiles WHERE guardian_id = $1`, guardianUserID,
	).Scan(&linkedCount)
	if err != nil {
		return nil, err
	}
	if linkedCount >= MaxHeartWarriorsPerGuardian {
		return nil, errors.New("Guardian sudah mencapai batas maksimal 3 Heart Warrior")
	}

	var link model.HeartWarriorProfileLink
	err = tx.QueryRow(ctx,
		`UPDATE heart_warrior_profiles
		 SET guardian_id = $1, paired_at = NOW(), pairing_code = NULL, pairing_code_expires_at = NULL
		 WHERE pairing_code = $2 AND guardian_id IS NULL AND pairing_code_expires_at > NOW()
		 RETURNING id, user_id, full_name, guardian_id, paired_at`,
		guardianUserID, code,
	).Scan(&link.HeartWarriorID, &link.HeartWarriorUserID, &link.FullName, &link.GuardianID, &link.PairedAt)

	// Same message for "no such code" and "code expired" — the caller has
	// no legitimate use for distinguishing the two, and distinguishing
	// them would let an attacker probe which codes once existed.
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, errors.New("Kode tidak valid atau sudah kedaluwarsa")
	}
	if err != nil {
		return nil, err
	}

	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}

	// S-3: bounded fire-and-forget. The bare `go SendToUsers(context.Background(), ...)`
	// had no timeout (a wedged send could hang the goroutine forever) and
	// dropped its error entirely. 10 s matches the other outbound ceilings;
	// notifyGuardiansBestEffort (5c) logs any failure. The pairing flow
	// itself never waits on this — the notification is informational.
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		notifyGuardiansBestEffort(ctx, s.notificationService, []string{link.HeartWarriorUserID}, link.HeartWarriorID,
			"Guardian Terhubung", "Guardian "+guardianName+" telah terhubung ke akun Anda",
			map[string]string{"type": "guardian_linked"}, "high", "guardian_linked")
	}()

	return &link, nil
}

// ListLinkedHeartWarriors returns every HW currently linked to the calling
// Guardian (up to MaxHeartWarriorsPerGuardian), most recently paired first.
func (s *PairingService) ListLinkedHeartWarriors(ctx context.Context, guardianUserID string) ([]model.HeartWarriorSummary, error) {
	return listLinkedHeartWarriors(ctx, s.pool, guardianUserID)
}

// UnlinkHeartWarrior removes the pairing between the calling Guardian and
// the given Heart Warrior (D3). The UPDATE is scoped by both id and
// guardian_id in the same WHERE clause — per the D1 lesson (section 3.2),
// never key a patient-data write on guardian_id alone — so a Guardian can
// only unlink a Heart Warrior actually assigned to them, never an
// arbitrary id belonging to someone else's patient.
//
// The old pairing_code is cleared too, so a leaked/overheard code from the
// previous pairing cannot be redeemed by a different Guardian afterwards;
// the Heart Warrior generates a fresh one via GET /pairing/my-code.
func (s *PairingService) UnlinkHeartWarrior(ctx context.Context, guardianUserID, heartWarriorID string) error {
	var hwUserID, fullName string
	err := s.pool.QueryRow(ctx,
		`UPDATE heart_warrior_profiles
		 SET guardian_id = NULL, paired_at = NULL, pairing_code = NULL, pairing_code_expires_at = NULL
		 WHERE id = $1 AND guardian_id = $2
		 RETURNING user_id, full_name`,
		heartWarriorID, guardianUserID,
	).Scan(&hwUserID, &fullName)
	if errors.Is(err, pgx.ErrNoRows) {
		return errors.New("Heart Warrior tidak ditemukan atau bukan milik Anda")
	}
	if err != nil {
		return err
	}

	// S-3: same bounded fire-and-forget as the link notification above.
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		notifyGuardiansBestEffort(ctx, s.notificationService, []string{hwUserID}, "",
			"Guardian Terputus", "Hubungan Anda dengan Guardian telah diputuskan",
			map[string]string{"type": "guardian_unlinked"}, "high", "guardian_unlinked")
	}()

	return nil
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
