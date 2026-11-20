package middleware

import (
	"net/http"
	"net/url"
	"strings"

	"github.com/gin-gonic/gin"
)

// CORSMiddleware returns the CORS policy for the API (item 4): browsers may
// only read responses from origins in [allowedOrigins] (set via
// CORS_ALLOWED_ORIGINS, comma-separated). When the list is empty the
// middleware falls back to a DEV-FRIENDLY default: only localhost /
// 127.0.0.1 / 10.0.2.2 (Android emulator host) origins on any port.
//
// Native mobile clients are unaffected by any of this: they never send an
// Origin header (CORS is a browser-enforced mechanism), and the middleware
// never blocks a request — it only decides whether the CORS *headers* that
// let a browser read the response are attached. Referenced by router.Setup;
// the `*` allow-everything it replaces was flagged B5 in
// reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md and only
// ever made sense while no web client existed.
func CORSMiddleware(allowedOrigins []string) gin.HandlerFunc {
	allowed := make(map[string]bool, len(allowedOrigins))
	for _, o := range allowedOrigins {
		if trimmed := strings.TrimSpace(o); trimmed != "" {
			allowed[trimmed] = true
		}
	}
	localhostFallback := len(allowed) == 0

	return func(c *gin.Context) {
		origin := c.GetHeader("Origin")
		if origin != "" && (allowed[origin] || (localhostFallback && isLocalDevOrigin(origin))) {
			// Echo the matched origin instead of `*`: an explicit origin
			// works for credentialed requests too, and a wrong origin
			// silently gets no CORS headers at all.
			c.Header("Access-Control-Allow-Origin", origin)
			c.Header("Vary", "Origin")
			c.Header("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
			c.Header("Access-Control-Allow-Headers", "Origin, Content-Type, Authorization")
		}

		if c.Request.Method == http.MethodOptions {
			// Preflight: 204 with or without the headers above — a browser
			// blocks itself when ACAO is missing, non-browser clients don't
			// send preflights at all.
			c.AbortWithStatus(http.StatusNoContent)
			return
		}
		c.Next()
	}
}

// isLocalDevOrigin reports whether origin points at a loopback host (any
// port) — the dev default when CORS_ALLOWED_ORIGINS is unset.
func isLocalDevOrigin(origin string) bool {
	u, err := url.Parse(origin)
	if err != nil || u.Host == "" {
		return false
	}
	switch u.Hostname() {
	case "localhost", "127.0.0.1", "::1", "10.0.2.2":
		return true
	}
	return false
}
