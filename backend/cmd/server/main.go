// Command server is the Valerion HTTP API entrypoint.
//
// It loads configuration, initializes the Firebase Admin SDK (or dev mode),
// opens the PostgreSQL pool, wires the Clean Architecture service layer, and
// starts the Gin router from internal/router.
package main

import (
	"context"
	"log"
	"os"
	"time"

	"github.com/angelique/valerion-backend/internal/config"
	"github.com/angelique/valerion-backend/internal/database"
	"github.com/angelique/valerion-backend/internal/router"
	"github.com/angelique/valerion-backend/internal/service"
)

func main() {
	cfg := config.Load()

	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	pool, err := database.NewPool(ctx, cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("[server] database: %v", err)
	}
	defer pool.Close()
	log.Println("[server] connected to postgres")

	// Migrations are opt-in: AGENTS.md <database> says never run migrations
	// against the owner's database automatically. Set RUN_MIGRATIONS=true to
	// apply migrations/*.sql on boot in a dev/CI environment.
	if os.Getenv("RUN_MIGRATIONS") == "true" {
		dir := getenv("MIGRATIONS_DIR", "./migrations")
		if err := database.RunMigrations(context.Background(), pool, dir); err != nil {
			log.Fatalf("[server] migrations: %v", err)
		}
		log.Printf("[server] migrations applied from %s", dir)
	}

	fb := config.InitFirebase(cfg.FirebaseCredentialsPath)

	// LLM classifier for Vale Voice (OpenRouter — see AGENTS.md <llm-config>).
	llmService := service.NewOpenRouterLLMService(cfg.OpenRouterAPIKey, cfg.OpenRouterBaseURL, cfg.OpenRouterModel)

	// Service layer.
	notificationService := service.NewNotificationService(pool, fb.Messaging)
	authService := service.NewAuthService(pool, fb.Auth, cfg.JWTSecret, cfg.JWTExpiryHours)
	profileService := service.NewProfileService(pool)
	pairingService := service.NewPairingService(pool, notificationService)
	medicationService := service.NewMedicationService(pool)
	emergencyService := service.NewEmergencyService(pool, notificationService)
	voiceService := service.NewVoiceService(pool, llmService, notificationService)
	guardianActivityService := service.NewGuardianActivityService(pool)
	guardianNotificationService := service.NewGuardianNotificationService(pool)

	r := router.Setup(
		authService,
		profileService,
		pairingService,
		medicationService,
		emergencyService,
		voiceService,
		guardianActivityService,
		guardianNotificationService,
	)

	addr := ":" + cfg.Port
	log.Printf("[server] listening on %s", addr)
	if err := r.Run(addr); err != nil {
		log.Fatalf("[server] exited: %v", err)
	}
}

func getenv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
