// Package config loads all runtime configuration from environment variables
// (via a .env file in development). Every value has a single source of truth
// here so the rest of the backend never reads os.Getenv directly.
package config

import (
	"log"
	"os"
	"strconv"
	"strings"

	"github.com/joho/godotenv"
)

// insecureDefaultJWTSecret is the placeholder shipped in source. Running
// with this value (or no value at all) means session tokens are forgeable
// by anyone who reads this file, so config.Load refuses to start rather
// than just warning.
const insecureDefaultJWTSecret = "valerion-secret-change-in-production"

type Config struct {
	Port        string
	DatabaseURL string

	// JWTSecret signs the session tokens the backend issues after Firebase
	// verification. JWTExpiryHours is 8 per the thesis spec (NFR: "JWT, 8h
	// expiry").
	JWTSecret      string
	JWTExpiryHours int

	// FirebaseCredentialsPath points at the Firebase Admin SDK service-account
	// JSON. When it and FirebaseCredentialsJSON are both empty the backend
	// runs in DEV MODE: Firebase ID tokens are not verified and FCM sends are
	// logged instead of dispatched.
	FirebaseCredentialsPath string

	// FirebaseCredentialsJSON holds the service-account JSON itself, for hosts
	// that provide secrets only as environment variables (e.g. Railway). Takes
	// precedence over FirebaseCredentialsPath. Never log this value.
	FirebaseCredentialsJSON string

	// AuthDevBypass must be explicitly set (AUTH_DEV_BYPASS=true) to allow
	// booting without Firebase credentials. This makes the unverified
	// dev-mode auth path an opt-in choice instead of the default outcome of
	// forgetting to configure credentials in a real deployment.
	AuthDevBypass bool

	// Vale Voice classifier — OpenRouter, OpenAI-compatible Chat Completions.
	// See AGENTS.md <llm-config>; do not change defaults without instruction.
	OpenRouterAPIKey  string
	OpenRouterBaseURL string
	OpenRouterModel   string

	// GeocodingAPIKey authorizes reverse-geocoding calls (HW coordinates ->
	// human-readable address) for the Guardian dashboard. Separate key from
	// MAPS_API_KEY (Android Maps SDK, client-side) — this one is server-side
	// only, never shipped to the app.
	GeocodingAPIKey string

	// EncryptionKey is the pgcrypto symmetric key for health-sensitive
	// columns (NFR-05: diagnosis, medication name/dose, home address,
	// comorbidities, allergies — see migration 014). Required, not
	// defaulted: an empty/placeholder key here would silently defeat the
	// whole point of NFR-05, same reasoning as JWTSecret below. No key
	// rotation support — losing/changing this key makes existing encrypted
	// rows unreadable (documented limitation, not fixed here).
	EncryptionKey string

	// TestSOSUserIDs is the allowlist of Heart Warrior user IDs permitted to
	// send `is_test` SOS payloads. Empty means the flag is always rejected:
	// an unauthenticated test path could silently disable Guardian alerts.
	TestSOSUserIDs []string

	// CORSAllowedOrigins is the browser-origin allowlist for CORS headers
	// (item 4). Native mobile clients never send an Origin header and are
	// unaffected. Empty = dev fallback: localhost/127.0.0.1/10.0.2.2 origins
	// only — production MUST set the real origins explicitly.
	CORSAllowedOrigins []string
}

func Load() *Config {
	_ = godotenv.Load()

	cfg := &Config{
		Port:                    getEnv("PORT", "8080"),
		DatabaseURL:             getEnv("DATABASE_URL", ""),
		JWTSecret:               getEnv("JWT_SECRET", insecureDefaultJWTSecret),
		JWTExpiryHours:          getEnvInt("JWT_EXPIRY_HOURS", 8),
		FirebaseCredentialsPath: getEnv("FIREBASE_CREDENTIALS_PATH", ""),
		FirebaseCredentialsJSON: getEnv("FIREBASE_CREDENTIALS_JSON", ""),
		AuthDevBypass:           getEnvBool("AUTH_DEV_BYPASS", false),
		OpenRouterAPIKey:        getEnv("OPENROUTER_API_KEY", ""),
		OpenRouterBaseURL:       getEnv("OPENROUTER_BASE_URL", "https://openrouter.ai/api/v1"),
		OpenRouterModel:         getEnv("OPENROUTER_MODEL", "google/gemini-3.1-flash-lite"),
		GeocodingAPIKey:         getEnv("GEOCODING_API_KEY", ""),
		EncryptionKey:           getEnv("ENCRYPTION_KEY", ""),
		TestSOSUserIDs:          splitCSV(getEnv("TEST_SOS_USER_IDS", "")),
		CORSAllowedOrigins:      splitCSV(getEnv("CORS_ALLOWED_ORIGINS", "")),
	}

	if cfg.DatabaseURL == "" {
		log.Fatal("[config] DATABASE_URL is required")
	}
	if cfg.JWTSecret == "" || cfg.JWTSecret == insecureDefaultJWTSecret {
		log.Fatal("[config] JWT_SECRET is unset or matches the insecure default — refusing to start. Set a real JWT_SECRET.")
	}
	if cfg.EncryptionKey == "" {
		log.Fatal("[config] ENCRYPTION_KEY is required (NFR-05 pgcrypto key for health-sensitive columns) — refusing to start.")
	}

	return cfg
}

// splitCSV parses a comma-separated env var into trimmed, non-empty values.
func splitCSV(raw string) []string {
	if strings.TrimSpace(raw) == "" {
		return nil
	}
	parts := strings.Split(raw, ",")
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		if v := strings.TrimSpace(p); v != "" {
			out = append(out, v)
		}
	}
	return out
}

func getEnv(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}

func getEnvBool(key string, fallback bool) bool {
	if v := os.Getenv(key); v != "" {
		if b, err := strconv.ParseBool(v); err == nil {
			return b
		}
		log.Printf("[config] %s is not a bool, using default %v", key, fallback)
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
