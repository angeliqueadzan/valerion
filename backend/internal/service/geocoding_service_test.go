package service

import (
	"bytes"
	"context"
	"errors"
	"log"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

type failingRoundTripper struct {
	err error
}

func (f failingRoundTripper) RoundTrip(*http.Request) (*http.Response, error) {
	return nil, f.err
}

// Phase H regression: transport errors wrap the full request URL inside
// *url.Error (including Google's ?key=...). Logs must never contain the key.
func TestGeocodingService_LogRedactsAPIKeyOnTransportFailure(t *testing.T) {
	const secretKey = "AIzaSySUPER_SECRET_KEY_DO_NOT_LOG"
	svc := NewGeocodingService(secretKey)
	svc.nominatimMinGap = 0
	svc.httpClient = &http.Client{Transport: failingRoundTripper{err: errors.New("dial tcp: i/o timeout")}}

	var buf bytes.Buffer
	origOut := log.Writer()
	log.SetOutput(&buf)
	defer log.SetOutput(origOut)

	got := svc.ReverseGeocode(context.Background(), -6.9730, 107.6303)
	if got != "" {
		t.Fatalf("expected empty address on transport failure, got %q", got)
	}
	if strings.Contains(buf.String(), secretKey) {
		t.Fatalf("log output leaked API key: %s", buf.String())
	}
	if !strings.Contains(buf.String(), "i/o timeout") {
		t.Fatalf("expected underlying error cause in log, got: %s", buf.String())
	}
}

// Phase B: Google returns a plus code as results[0] and a street_address as
// results[1]; parser must pick the street address.
func TestPickGoogleAddress_PrefersStreetOverPlusCode(t *testing.T) {
	results := []geocodingResult{
		{FormattedAddress: "2JGJ+R4 Bandung", Types: []string{"plus_code"}},
		{FormattedAddress: "Jl. Telekomunikasi No. 1, Dayeuhkolot, Bandung", Types: []string{"street_address"}},
	}
	if got := pickGoogleAddress(results); got != "Jl. Telekomunikasi No. 1, Dayeuhkolot, Bandung" {
		t.Fatalf("got %q, want street_address", got)
	}
}

// Phase B: When Google returns REQUEST_DENIED (closed billing), service falls
// back automatically to OpenStreetMap Nominatim and caches the resolved result.
func TestGeocodingService_FallsBackToNominatimAndCaches(t *testing.T) {
	googleSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"status":"REQUEST_DENIED","error_message":"You must enable Billing"}`))
	}))
	defer googleSrv.Close()

	var nomCalls atomic.Int32
	nomSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		nomCalls.Add(1)
		if r.Header.Get("User-Agent") == "" {
			t.Errorf("missing User-Agent header on Nominatim request")
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{
			"display_name": "Jalan Telekomunikasi, Citeureup, Dayeuhkolot, Kabupaten Bandung, Jawa Barat",
			"address": {
				"road": "Jalan Telekomunikasi",
				"village": "Citeureup",
				"county": "Kabupaten Bandung"
			}
		}`))
	}))
	defer nomSrv.Close()

	svc := NewGeocodingService("dummy-key")
	svc.googleBaseURL = googleSrv.URL
	svc.nominatimBaseURL = nomSrv.URL
	svc.nominatimMinGap = 0

	got1 := svc.ReverseGeocode(context.Background(), -6.97301, 107.63031)
	want := "Jalan Telekomunikasi, Citeureup, Kabupaten Bandung"
	if got1 != want {
		t.Fatalf("first call = %q, want %q", got1, want)
	}

	// Second call within ~11m (same 4-decimal key) must hit cache.
	got2 := svc.ReverseGeocode(context.Background(), -6.97304, 107.63034)
	if got2 != want {
		t.Fatalf("second call = %q, want %q", got2, want)
	}
	if nomCalls.Load() != 1 {
		t.Fatalf("nominatim calls = %d, want 1 (cached)", nomCalls.Load())
	}
}
