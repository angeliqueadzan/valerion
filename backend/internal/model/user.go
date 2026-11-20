package model

import "time"

// Role values. An account has no role until the user picks one after first
// login (POST /auth/role).
const (
	RoleHeartWarrior = "heart_warrior"
	RoleGuardian     = "guardian"
)

// User is one row of the users table. One phone number == one account,
// shared by both roles from a single Flutter codebase.
type User struct {
	ID          string    `json:"id"`
	PhoneNumber string    `json:"phone_number"`
	FirebaseUID string    `json:"firebase_uid"`
	Role        string    `json:"role"`
	FCMToken    string    `json:"fcm_token,omitempty"`
	CreatedAt   time.Time `json:"created_at"`
}

// RegisterOrLoginRequest is sent right after Firebase phone auth on the client.
// FirebaseIDToken is verified with the Admin SDK when the backend has
// credentials configured; PhoneNumber / FirebaseUID are the dev-mode fallback
// identity when it does not.
type RegisterOrLoginRequest struct {
	FirebaseIDToken string `json:"firebase_id_token"`
	PhoneNumber     string `json:"phone_number" binding:"required"`
	FirebaseUID     string `json:"firebase_uid"`
}

// RefreshRequest is the whole body of POST /auth/refresh. Identity and role
// are NEVER taken from the request: the phone number comes from the verified
// token's claim and the role from the database.
type RefreshRequest struct {
	FirebaseIDToken string `json:"firebase_id_token" binding:"required"`
}

type SelectRoleRequest struct {
	Role string `json:"role" binding:"required,oneof=heart_warrior guardian"`
}

// AuthResponse carries the backend-issued session JWT plus the user record.
type AuthResponse struct {
	Token string `json:"token"`
	User  User   `json:"user"`
}
