package middleware

import (
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"

	"github.com/angelique/valerion-backend/internal/service"
)

// AuthMiddleware validates the backend-issued session JWT on the Authorization
// header and stashes the identity on the gin context. Handlers read it via
// c.Get("user_id") / c.Get("role").
func AuthMiddleware(authService *service.AuthService) gin.HandlerFunc {
	return func(c *gin.Context) {
		header := c.GetHeader("Authorization")
		if !strings.HasPrefix(header, "Bearer ") {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "missing or malformed Authorization header"})
			return
		}

		token := strings.TrimSpace(strings.TrimPrefix(header, "Bearer "))
		claims, err := authService.ParseToken(token)
		if err != nil {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "invalid or expired token"})
			return
		}

		c.Set("user_id", claims.UserID)
		c.Set("role", claims.Role)
		c.Next()
	}
}

// RoleMiddleware rejects any request whose token role is not the required one.
// Must run after AuthMiddleware.
func RoleMiddleware(required string) gin.HandlerFunc {
	return func(c *gin.Context) {
		role, _ := c.Get("role")
		if role != required {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{"error": "this action requires the " + required + " role"})
			return
		}
		c.Next()
	}
}
