// Package config loads all runtime configuration from environment variables
// (via a .env file in development). Every value has a single source of truth
// here so the rest of the backend never reads os.Getenv directly.
package config

import (
	"log"
	"os"
	"strconv"

	"github.com/joho/godotenv"
)

type Config struct {
	Port        string
	DatabaseURL string

	// JWTSecret signs the session tokens the backend issues after Firebase
	// verification. JWTExpiryHours is 8 per the thesis spec (NFR: "JWT, 8h
	// expiry").
	JWTSecret      string
	JWTExpiryHours int

	// FirebaseCredentialsPath points at the Firebase Admin SDK service-account
	// JSON. When empty the backend runs in DEV MODE: Firebase ID tokens are
	// not verified and FCM sends are logged instead of dispatched.
	FirebaseCredentialsPath string

	// Vale Voice classifier — OpenRouter, OpenAI-compatible Chat Completions.
	// See AGENTS.md <llm-config>; do not change defaults without instruction.
	OpenRouterAPIKey  string
	OpenRouterBaseURL string
	OpenRouterModel   string
}

func Load() *Config {
	_ = godotenv.Load()

	cfg := &Config{
		Port:                    getEnv("PORT", "8080"),
		DatabaseURL:             getEnv("DATABASE_URL", ""),
		JWTSecret:               getEnv("JWT_SECRET", "valerion-secret-change-in-production"),
		JWTExpiryHours:          getEnvInt("JWT_EXPIRY_HOURS", 8),
		FirebaseCredentialsPath: getEnv("FIREBASE_CREDENTIALS_PATH", ""),
		OpenRouterAPIKey:        getEnv("OPENROUTER_API_KEY", ""),
		OpenRouterBaseURL:       getEnv("OPENROUTER_BASE_URL", "https://openrouter.ai/api/v1"),
		OpenRouterModel:         getEnv("OPENROUTER_MODEL", "google/gemini-3.1-flash-lite"),
	}

	if cfg.DatabaseURL == "" {
		log.Fatal("[config] DATABASE_URL is required")
	}
	if cfg.JWTSecret == "valerion-secret-change-in-production" {
		log.Println("[config] WARNING: JWT_SECRET is unset — using the insecure default. Do not deploy like this.")
	}

	return cfg
}

func getEnv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func getEnvInt(key string, fallback int) int {
	if v := os.Getenv(key); v != "" {
		if n, err := strconv.Atoi(v); err == nil {
			return n
		}
		log.Printf("[config] %s is not an integer, using default %d", key, fallback)
	}
	return fallback
}
