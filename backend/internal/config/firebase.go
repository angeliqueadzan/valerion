package config

import (
	"context"
	"log"

	firebase "firebase.google.com/go/v4"
	"firebase.google.com/go/v4/auth"
	"firebase.google.com/go/v4/messaging"
	"google.golang.org/api/option"
)

// FirebaseClients bundles the Admin SDK clients the backend needs: Auth for
// verifying phone-auth ID tokens, Messaging for FCM dispatch. Both are nil in
// dev mode (no credentials file) — callers must nil-check.
type FirebaseClients struct {
	Auth      *auth.Client
	Messaging *messaging.Client
}

// InitFirebase initializes the Firebase Admin SDK from a service-account JSON
// file. When credentialsPath is empty the backend runs in DEV MODE: it returns
// an empty struct, ID tokens are trusted as-is, and FCM sends are logged only.
// Callers must only reach this with an empty path when AUTH_DEV_BYPASS was
// explicitly set (see cmd/server/main.go) — never run production without the
// credentials file.
func InitFirebase(credentialsPath string) *FirebaseClients {
	if credentialsPath == "" {
		log.Println("[firebase] FIREBASE_CREDENTIALS_PATH unset, AUTH_DEV_BYPASS enabled — DEV MODE: no ID-token verification, FCM sends are logged only")
		return &FirebaseClients{}
	}

	ctx := context.Background()
	app, err := firebase.NewApp(ctx, nil, option.WithCredentialsFile(credentialsPath))
	if err != nil {
		log.Fatalf("[firebase] init app: %v", err)
	}

	authClient, err := app.Auth(ctx)
	if err != nil {
		log.Fatalf("[firebase] init auth client: %v", err)
	}

	msgClient, err := app.Messaging(ctx)
	if err != nil {
		log.Fatalf("[firebase] init messaging client: %v", err)
	}

	log.Println("[firebase] Admin SDK initialized")
	return &FirebaseClients{Auth: authClient, Messaging: msgClient}
}
