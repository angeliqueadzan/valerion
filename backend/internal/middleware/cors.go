package middleware

import (
	"net/http"

	"github.com/gin-gonic/gin"
)

// CORSMiddleware allows the Flutter clients (and local tooling) to call the API
// cross-origin. Referenced by router.Setup; the original lived alongside
// auth.go and was lost in the data-loss incident.
//
// Access-Control-Allow-Origin: * is intentional here, not a gap (flagged B5
// in reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md, resolved
// 2026-10-16): this API is consumed only by the Heart Warrior/Guardian
// mobile apps, never a browser — CORS is a browser-enforced mechanism, so it
// has no effect on mobile HTTP clients regardless of this setting. Revisit
// (restrict to a real origin whitelist) only if a web dashboard is ever added.
func CORSMiddleware() gin.HandlerFunc {
	return func(c *gin.Context) {
		c.Header("Access-Control-Allow-Origin", "*")
		c.Header("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
		c.Header("Access-Control-Allow-Headers", "Origin, Content-Type, Authorization")

		if c.Request.Method == http.MethodOptions {
			c.AbortWithStatus(http.StatusNoContent)
			return
		}
		c.Next()
	}
}
