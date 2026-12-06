package handler

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/angelique/valerion-backend/internal/service"
	"github.com/gin-gonic/gin"
)

func TestSavedLocationHandler_ReverseGeocodeValidation(t *testing.T) {
	gin.SetMode(gin.TestMode)
	svc := service.NewSavedLocationService(nil, nil)
	h := NewSavedLocationHandler(svc, nil)

	r := gin.New()
	r.GET("/reverse-geocode", h.ReverseGeocode)

	cases := []struct {
		name       string
		query      string
		wantStatus int
		wantAddr   string
	}{
		{"missing lat", "?lng=107.63", http.StatusBadRequest, ""},
		{"lat out of range", "?lat=95&lng=107.63", http.StatusBadRequest, ""},
		{"lng out of range", "?lat=-6.9&lng=181", http.StatusBadRequest, ""},
		{"valid without geocoding key returns empty address", "?lat=-6.973&lng=107.63", http.StatusOK, ""},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodGet, "/reverse-geocode"+tc.query, nil)
			w := httptest.NewRecorder()
			r.ServeHTTP(w, req)

			if w.Code != tc.wantStatus {
				t.Fatalf("status = %d, want %d (body: %s)", w.Code, tc.wantStatus, w.Body.String())
			}
			if tc.wantStatus == http.StatusOK {
				var body map[string]string
				if err := json.Unmarshal(w.Body.Bytes(), &body); err != nil {
					t.Fatalf("decode body: %v", err)
				}
				if body["address"] != tc.wantAddr {
					t.Fatalf("address = %q, want %q", body["address"], tc.wantAddr)
				}
			}
		})
	}
}
