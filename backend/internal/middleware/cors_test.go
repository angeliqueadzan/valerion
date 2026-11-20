package middleware

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
)

// Item 4: the CORS policy is an explicit allowlist (CORS_ALLOWED_ORIGINS)
// with a dev fallback for loopback origins — replacing the old
// Access-Control-Allow-Origin: * (audit M-4 / B5). Native mobile clients are
// unaffected by any of it: they never send Origin (CORS is browser-enforced)
// and the middleware never blocks a request.

func _cors(t *testing.T, allowed []string, origin string, method string) (*httptest.ResponseRecorder, string) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(CORSMiddleware(allowed))
	r.GET("/ping", func(c *gin.Context) { c.String(http.StatusOK, "pong") })
	r.OPTIONS("/ping", func(c *gin.Context) { c.String(http.StatusOK, "pong") })

	req := httptest.NewRequest(method, "/ping", nil)
	if origin != "" {
		req.Header.Set("Origin", origin)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w, w.Header().Get("Access-Control-Allow-Origin")
}

func TestCORS_NoOriginHeaderGetsNoCORSHeaders(t *testing.T) {
	w, acao := _cors(t, nil, "", http.MethodGet)
	if w.Code != http.StatusOK {
		t.Fatalf("non-browser request must pass through, got %d", w.Code)
	}
	if acao != "" {
		t.Fatalf("a request without Origin must not get ACAO, got %q", acao)
	}
}

func TestCORS_DevFallbackAllowsLoopbackOriginsOnly(t *testing.T) {
	cases := []struct {
		origin string
		want   string
	}{
		{"http://localhost:5173", "http://localhost:5173"},
		{"http://127.0.0.1:3000", "http://127.0.0.1:3000"},
		{"http://10.0.2.2:8080", "http://10.0.2.2:8080"},
		{"https://evil.example.com", ""},
	}
	for _, tc := range cases {
		_, acao := _cors(t, nil, tc.origin, http.MethodGet)
		if acao != tc.want {
			t.Errorf("origin %q: ACAO = %q, want %q", tc.origin, acao, tc.want)
		}
	}
}

func TestCORS_ExplicitAllowlistReplacesFallback(t *testing.T) {
	allowed := []string{"https://dashboard.valerion.id"}
	// localhost is NOT allowed anymore once an explicit list exists.
	_, acao := _cors(t, allowed, "http://localhost:5173", http.MethodGet)
	if acao != "" {
		t.Fatalf("explicit list must replace the dev fallback, got %q", acao)
	}
	_, acao = _cors(t, allowed, "https://dashboard.valerion.id", http.MethodGet)
	if acao != "https://dashboard.valerion.id" {
		t.Fatalf("listed origin must be echoed, got %q", acao)
	}
}

func TestCORS_PreflightCarriesHeadersOnlyForAllowedOrigin(t *testing.T) {
	w, acao := _cors(t, nil, "http://localhost:5173", http.MethodOptions)
	if w.Code != http.StatusNoContent {
		t.Fatalf("preflight must answer 204, got %d", w.Code)
	}
	if acao == "" {
		t.Fatal("allowed-origin preflight must carry ACAO")
	}

	w, acao = _cors(t, nil, "https://evil.example.com", http.MethodOptions)
	if w.Code != http.StatusNoContent {
		t.Fatalf("preflight still answers 204, got %d", w.Code)
	}
	if acao != "" {
		t.Fatalf("disallowed-origin preflight must NOT carry ACAO, got %q", acao)
	}
}

func TestCORS_VaryOriginIsSetForBrowserCaching(t *testing.T) {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(CORSMiddleware(nil))
	r.GET("/ping", func(c *gin.Context) {})

	req := httptest.NewRequest(http.MethodGet, "/ping", nil)
	req.Header.Set("Origin", "http://localhost:3000")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	if got := w.Header().Get("Vary"); got != "Origin" {
		t.Fatalf("Vary: Origin must be set when the response depends on it, got %q", got)
	}
}
