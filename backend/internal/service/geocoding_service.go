package service

import (
	"context"
	"encoding/json"
	"log"
	"net/http"
	"net/url"
	"strconv"
	"time"
)

// GeocodingService turns a GPS coordinate into a human-readable address via
// Google's Geocoding API. This is a server-side call authorized by
// GEOCODING_API_KEY, deliberately separate from the client-side MAPS_API_KEY
// the Android Maps SDK uses — a key restricted to "Android apps" (as
// MAPS_API_KEY is) would reject every call made from here.
//
// Address lookup is best-effort UX enrichment for the Guardian dashboard,
// not a safety-critical data path: an empty API key, a request error, a
// non-2xx response, or a non-OK API status all resolve to "" with a logged
// reason, and the caller falls back to showing raw coordinates.
type GeocodingService struct {
	apiKey     string
	httpClient *http.Client
}

func NewGeocodingService(apiKey string) *GeocodingService {
	return &GeocodingService{
		apiKey:     apiKey,
		httpClient: &http.Client{Timeout: 5 * time.Second},
	}
}

type geocodingResponse struct {
	Status  string `json:"status"`
	Results []struct {
		FormattedAddress string `json:"formatted_address"`
	} `json:"results"`
	ErrorMessage string `json:"error_message"`
}

// ReverseGeocode returns the formatted address for (lat, lng), or "" when
// unavailable for any reason. It intentionally never returns an error:
// every failure class here (disabled, timeout, bad status, API-level
// REQUEST_DENIED/OVER_QUERY_LIMIT/ZERO_RESULTS) is still just "no address",
// and the caller (SavedLocationService) must keep returning the coordinates
// it already has regardless.
func (s *GeocodingService) ReverseGeocode(ctx context.Context, lat, lng float64) string {
	if s.apiKey == "" {
		return ""
	}

	q := url.Values{}
	q.Set("latlng", strconv.FormatFloat(lat, 'f', 6, 64)+","+strconv.FormatFloat(lng, 'f', 6, 64))
	q.Set("key", s.apiKey)
	q.Set("language", "id")
	reqURL := "https://maps.googleapis.com/maps/api/geocode/json?" + q.Encode()

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, reqURL, nil)
	if err != nil {
		log.Printf("[geocoding] build request failed: %v", err)
		return ""
	}

	resp, err := s.httpClient.Do(req)
	if err != nil {
		log.Printf("[geocoding] request failed: %v", err)
		return ""
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		log.Printf("[geocoding] non-2xx status: %d", resp.StatusCode)
		return ""
	}

	var parsed geocodingResponse
	if err := json.NewDecoder(resp.Body).Decode(&parsed); err != nil {
		log.Printf("[geocoding] decode response failed: %v", err)
		return ""
	}

	if parsed.Status != "OK" || len(parsed.Results) == 0 {
		// REQUEST_DENIED / OVER_QUERY_LIMIT usually mean a Cloud Console
		// misconfiguration (billing, API not enabled, key restricted to
		// Android apps) rather than a transient issue — logged distinctly
		// from a plain ZERO_RESULTS so it is diagnosable from server logs.
		log.Printf("[geocoding] no result: status=%s detail=%s", parsed.Status, parsed.ErrorMessage)
		return ""
	}

	return parsed.Results[0].FormattedAddress
}
