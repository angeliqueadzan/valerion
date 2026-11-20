package service

import (
	"context"
	"errors"
	"fmt"
	"log"
	"time"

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
	notification         alertDispatcher
	guardianNotification *GuardianNotificationService
}

func NewVoiceService(pool *pgxpool.Pool, llm *OpenRouterLLMService, notification alertDispatcher, guardianNotification *GuardianNotificationService) *VoiceService {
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

	// NFR-01: the LLM hop is measured separately from the handler total, so a
	// slow response can be attributed instead of guessed. No transcript in
	// this line (AGENTS.md §5).
	llmStart := time.Now()
	result, err := s.llm.ClassifyIntent(ctx, transcript)
	llmMS := time.Since(llmStart).Milliseconds()
	if err != nil {
		// Timeouts and non-2xx must carry a duration too, or the slowest
		// requests are exactly the ones with no number.
		log.Printf("[Vale Voice] LLM classification error after %d ms: %v", llmMS, err)
		return nil, fmt.Errorf("intent classification failed: %w", err)
	}

	// Strict parse (K-08, AGENTS.md §3.3 item 1): a label with no router
	// entry is a classification FAILURE. It used to be coerced to
	// TIDAK_DIKENAL, which hid a classifier fault inside a legitimate class.
	// ClassifyIntent already rejects out-of-enum labels; this second check
	// guards the invariant "every label that reaches the router has a route"
	// in case the two lists ever drift apart.
	intent := result.Intent
	if _, ok := intentRouterTable[intent]; !ok {
		log.Printf("[Vale Voice] classification failure class=%s (label has no route, llm_ms=%d)", LLMFailureOutOfEnum, llmMS)
		return nil, fmt.Errorf("intent classification failed: %w", &ClassificationError{
			Class: LLMFailureOutOfEnum, RawResponse: result.RawResponse,
		})
	}
	log.Printf("[Vale Voice] parsed intent label: %s (llm_ms=%d)", intent, llmMS)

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

	// BANTUAN notifies the Guardian via FCM AND via the persisted
	// guardian_notifications feed (GET /guardian/notifications, already
	// polled by the Guardian app). The feed is the durable record; FCM is the
	// timely one.
	if intent == model.IntentBantuan {
		if guardianID, hwProfileID, gErr := s.hwGuardian(ctx, hwUserID); gErr == nil && guardianID != nil {
			notifyGuardiansBestEffort(ctx, s.notification, []string{*guardianID}, hwProfileID,
				"Permintaan Bantuan", "Heart Warrior Anda meminta untuk dihubungi.",
				map[string]string{"type": "bantuan", "hw_id": hwProfileID}, "high", "bantuan")
			if s.guardianNotification != nil {
				if err := s.guardianNotification.Create(ctx, hwProfileID, model.NotificationBantuan,
					"Permintaan Bantuan", "Heart Warrior Anda meminta untuk dihubungi."); err != nil {
					log.Printf("[voice] inbox insert failed (bantuan): %v", err)
				}
			}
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
