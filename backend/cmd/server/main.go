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
		if err := database.RunMigrations(context.Background(), pool, dir, cfg.EncryptionKey); err != nil {
			log.Fatalf("[server] migrations: %v", err)
		}
		log.Printf("[server] migrations applied from %s", dir)
	}

	if cfg.FirebaseCredentialsPath == "" && cfg.FirebaseCredentialsJSON == "" && !cfg.AuthDevBypass {
		log.Fatal("[server] Firebase credentials are unset — refusing to start with unverified phone auth. Set FIREBASE_CREDENTIALS_PATH or FIREBASE_CREDENTIALS_JSON, or explicitly set AUTH_DEV_BYPASS=true for local dev only.")
	}

	fb := config.InitFirebase(cfg.FirebaseCredentialsPath, cfg.FirebaseCredentialsJSON)

	// LLM classifier for Vale Voice (OpenRouter — see AGENTS.md <llm-config>).
	llmService := service.NewOpenRouterLLMService(cfg.OpenRouterAPIKey, cfg.OpenRouterBaseURL, cfg.OpenRouterModel)

	// Service layer.
	notificationService := service.NewNotificationService(pool, fb.Messaging)
	authService := service.NewAuthService(pool, fb.Auth, cfg.JWTSecret, cfg.JWTExpiryHours, cfg.EncryptionKey)
	profileService := service.NewProfileService(pool, cfg.EncryptionKey)
	pairingService := service.NewPairingService(pool, notificationService)
	medicationService := service.NewMedicationService(pool, cfg.EncryptionKey)
	medicationService.SetSchedulePush(notificationService)
	guardianNotificationService := service.NewGuardianNotificationService(pool, cfg.EncryptionKey)
	emergencyService := service.NewEmergencyService(pool, notificationService, guardianNotificationService, cfg.TestSOSUserIDs)
	voiceService := service.NewVoiceService(pool, llmService, notificationService, guardianNotificationService)
	guardianActivityService := service.NewGuardianActivityService(pool, cfg.EncryptionKey)
	geocodingService := service.NewGeocodingService(cfg.GeocodingAPIKey)
	savedLocationService := service.NewSavedLocationService(pool, geocodingService)

	r := router.Setup(
		authService,
		profileService,
		pairingService,
		medicationService,
		emergencyService,
		voiceService,
		guardianActivityService,
		guardianNotificationService,
		savedLocationService,
		cfg.CORSAllowedOrigins,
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
