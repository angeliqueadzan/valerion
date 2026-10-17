package service

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"log"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/angelique/valerion-backend/internal/model"
)

// VoiceService is the Vale Voice intent router. The LLM produces only a label;
// this file maps that label deterministically to an action and a STATIC
// response template. The LLM never generates user-facing text
// (AGENTS.md <vale-voice-scope>).
type VoiceService struct {
	pool                 *pgxpool.Pool
	llm                  *OpenRouterLLMService
	notification         *NotificationService
	guardianNotification *GuardianNotificationService
}

func NewVoiceService(pool *pgxpool.Pool, llm *OpenRouterLLMService, notification *NotificationService, guardianNotification *GuardianNotificationService) *VoiceService {
	return &VoiceService{pool: pool, llm: llm, notification: notification, guardianNotification: guardianNotification}
}

// routerOutput is the static per-intent template table. Editing these strings
// is a UX change, not a model change — Bab 4 eval numbers are unaffected.
type routerOutput struct {
	action  string
	message string
	showSOS bool
}

var intentRouterTable = map[string]routerOutput{
	model.IntentDarurat: {
		action:  "trigger_sos",
		message: "Baik, saya panggil bantuan darurat sekarang. Tetap tenang.",
		showSOS: true,
	},
	model.IntentObat: {
		action:  "open_medication",
		message: "Baik, saya buka jadwal obat Anda.",
	},
	model.IntentBantuan: {
		action:  "notify_guardian",
		message: "Baik, saya beri tahu Guardian Anda sekarang.",
	},
	model.IntentGejala: {
		action:  "confirm_yellow_alert",
		message: "Apakah Anda ingin saya beri tahu Guardian?",
	},
	model.IntentTidakDikenal: {
		action:  "retry",
		message: "Maaf, saya tidak mengerti. Bisa diulang?",
	},
}

// ProcessCommand runs one STT transcript through classification and the intent
// router. Each pipeline stage is logged separately (AGENTS.md <logging>).
//
// On a classification error it returns the error — it deliberately does NOT
// fall back to the baseline keyword classifier (AGENTS.md <baseline-classifier>:
// "It is not a production fallback"). The Flutter client's own retry counter
// escalates to SOS after two failures.
func (s *VoiceService) ProcessCommand(ctx context.Context, hwUserID, transcript string, consecutiveUnknown int) (*model.VoiceCommandResponse, error) {
	log.Printf("[Vale Voice] STT transcript received: %d chars", len(transcript))

	result, err := s.llm.ClassifyIntent(ctx, transcript, s.patientContext(ctx, hwUserID))
	if err != nil {
		log.Printf("[Vale Voice] LLM classification error: %v", err)
		return nil, fmt.Errorf("intent classification failed: %w", err)
	}

	intent := result.Intent
	if _, ok := intentRouterTable[intent]; !ok {
		log.Printf("[Vale Voice] LLM returned unknown label %q, treating as %s", intent, model.IntentTidakDikenal)
		intent = model.IntentTidakDikenal
	}
	log.Printf("[Vale Voice] parsed intent label: %s", intent)

	out := intentRouterTable[intent]
	resp := &model.VoiceCommandResponse{
		Intent:  intent,
		Action:  out.action,
		Message: out.message,
		ShowSOS: out.showSOS,
	}

	// TIDAK_DIKENAL twice in a row escalates to the SOS UI.
	if intent == model.IntentTidakDikenal && consecutiveUnknown+1 >= 2 {
		resp.ShowSOS = true
	}

	// BANTUAN notifies the Guardian via FCM, AND via the persisted
	// guardian_notifications feed (GET /guardian/notifications, already
	// polled by the Guardian app). The FCM leg alone is not enough today:
	// the Flutter client has no FCM registration code yet (docs/FCM_STATUS.md),
	// so SendToUsers always finds zero registered devices in practice — this
	// was F6 in reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md,
	// resolved 2026-10-16. The notifications feed works independently of FCM.
	if intent == model.IntentBantuan {
		if guardianID, hwProfileID, gErr := s.hwGuardian(ctx, hwUserID); gErr == nil && guardianID != nil {
			_ = s.notification.SendToUsers(ctx, []string{*guardianID},
				"Permintaan Bantuan", "Heart Warrior Anda meminta untuk dihubungi.",
				map[string]string{"type": "bantuan", "hw_id": hwProfileID}, "high")
			s.guardianNotification.Create(ctx, hwProfileID, "bantuan",
				"Permintaan Bantuan", "Heart Warrior Anda meminta untuk dihubungi.")
		}
	}

	s.logCommand(ctx, hwUserID, transcript, intent, out.action)
	log.Printf("[Vale Voice] router action taken: %s", out.action)
	return resp, nil
}

func (s *VoiceService) hwGuardian(ctx context.Context, hwUserID string) (*string, string, error) {
	var guardianID *string
	var profileID string
	err := s.pool.QueryRow(ctx,
		`SELECT id, guardian_id FROM heart_warrior_profiles WHERE user_id = $1`, hwUserID,
	).Scan(&profileID, &guardianID)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, "", errors.New("heart warrior profile not found")
	}
	return guardianID, profileID, err
}

// patientContext loads the HW's age + primary diagnosis for the LLM system
// prompt. Missing profile, missing fields, or any query error yields nil —
// the classifier then falls back to the static base prompt (fail-safe: a
// logging-stage lookup must never fail the voice request).
func (s *VoiceService) patientContext(ctx context.Context, hwUserID string) *PatientContext {
	var age sql.NullInt64
	var diagnosis sql.NullString
	if err := s.pool.QueryRow(ctx,
		`SELECT age, primary_diagnosis FROM heart_warrior_profiles WHERE user_id = $1`, hwUserID,
	).Scan(&age, &diagnosis); err != nil {
		return nil
	}
	var pc PatientContext
	if age.Valid {
		a := int(age.Int64)
		pc.Age = &a
	}
	if diagnosis.Valid && diagnosis.String != "" {
		d := diagnosis.String
		pc.Diagnosis = &d
	}
	if pc.Age == nil && pc.Diagnosis == nil {
		return nil
	}
	return &pc
}

func (s *VoiceService) logCommand(ctx context.Context, hwUserID, transcript, intent, action string) {
	var profileID *string
	if id, err := heartWarriorProfileIDForUser(ctx, s.pool, hwUserID); err == nil {
		profileID = &id
	}
	if _, err := s.pool.Exec(ctx,
		`INSERT INTO voice_command_logs (heart_warrior_id, transcript, intent, action) VALUES ($1, $2, $3, $4)`,
		profileID, transcript, intent, action,
	); err != nil {
		log.Printf("[Vale Voice] voice_command_logs insert failed: %v", err)
	}
}
