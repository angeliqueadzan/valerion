package service

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	defaultGoogleGeocodeURL = "https://maps.googleapis.com/maps/api/geocode/json"
	defaultNominatimURL     = "https://nominatim.openstreetmap.org/reverse"
	nominatimUserAgent      = "Valerion-SafetyApp/1.0 (telkom-university-thesis)"
	geocodeCacheMaxEntries  = 1000
	geocodeCacheTTL         = 24 * time.Hour
	defaultNominatimGap     = 1100 * time.Millisecond
)

type cachedAddress struct {
	address   string
	expiresAt time.Time
}

// GeocodingService turns a GPS coordinate into a human-readable address.
// It tries Google's Geocoding API first when GEOCODING_API_KEY is configured,
// and falls back automatically to OpenStreetMap Nominatim when Google is
// unavailable (empty key, closed billing / REQUEST_DENIED, quota, or network
// error).
//
// Address lookup is best-effort UX enrichment for the Guardian dashboard,
// not a safety-critical data path: every failure resolves to "" with a
// redacted log line (never printing query parameters or API keys), and the
// caller keeps returning raw coordinates.
type GeocodingService struct {
	apiKey              string
	httpClient          *http.Client
	googleBaseURL       string
	nominatimBaseURL    string
	nominatimMinGap     time.Duration
	cacheMu             sync.Mutex
	cache               map[string]cachedAddress
	nominatimMu         sync.Mutex
	lastNominatimCallAt time.Time
}

func NewGeocodingService(apiKey string) *GeocodingService {
	return &GeocodingService{
		apiKey:           apiKey,
		httpClient:       &http.Client{Timeout: 5 * time.Second},
		googleBaseURL:    defaultGoogleGeocodeURL,
		nominatimBaseURL: defaultNominatimURL,
		nominatimMinGap:  defaultNominatimGap,
		cache:            make(map[string]cachedAddress),
	}
}

type geocodingResult struct {
	FormattedAddress string   `json:"formatted_address"`
	Types            []string `json:"types"`
}

type geocodingResponse struct {
	Status       string            `json:"status"`
	Results      []geocodingResult `json:"results"`
	ErrorMessage string            `json:"error_message"`
}

type nominatimResponse struct {
	DisplayName string `json:"display_name"`
	Address     struct {
		Road          string `json:"road"`
		Pedestrian    string `json:"pedestrian"`
		Residential   string `json:"residential"`
		Neighbourhood string `json:"neighbourhood"`
		Suburb        string `json:"suburb"`
		Village       string `json:"village"`
		Town          string `json:"town"`
		CityDistrict  string `json:"city_district"`
		City          string `json:"city"`
		County        string `json:"county"`
		State         string `json:"state"`
	} `json:"address"`
}

// redactErr strips *url.Error wrappers so outbound query parameters (such as
// Google's `key=...`) can never be printed to server logs.
func redactErr(err error) string {
	if err == nil {
		return ""
	}
	var urlErr *url.Error
	if errors.As(err, &urlErr) && urlErr.Err != nil {
		return urlErr.Err.Error()
	}
	return err.Error()
}

// pickGoogleAddress prefers a street/route/premise address over a leading
// plus-code result ("7X8Q+..."), falling back to the first result.
func pickGoogleAddress(results []geocodingResult) string {
	if len(results) == 0 {
		return ""
	}
	for _, r := range results {
		if r.FormattedAddress == "" {
			continue
		}
		for _, typ := range r.Types {
			if typ == "street_address" || typ == "route" || typ == "premise" {
				return r.FormattedAddress
			}
		}
	}
	return results[0].FormattedAddress
}

// formatNominatimAddress builds a concise Indonesian street address from
// Nominatim's structured fields, falling back to DisplayName when sparse.
func formatNominatimAddress(n nominatimResponse) string {
	road := firstNonEmpty(n.Address.Road, n.Address.Pedestrian, n.Address.Residential)
	area := firstNonEmpty(n.Address.Village, n.Address.Suburb, n.Address.Neighbourhood, n.Address.CityDistrict)
	city := firstNonEmpty(n.Address.City, n.Address.Town, n.Address.County, n.Address.State)

	parts := make([]string, 0, 3)
	for _, p := range []string{road, area, city} {
		p = strings.TrimSpace(p)
		if p == "" {
			continue
		}
		dup := false
		for _, existing := range parts {
			if strings.EqualFold(existing, p) {
				dup = true
				break
			}
		}
		if !dup {
			parts = append(parts, p)
		}
	}
	if len(parts) > 0 {
		return strings.Join(parts, ", ")
	}
	return strings.TrimSpace(n.DisplayName)
}

func firstNonEmpty(vals ...string) string {
	for _, v := range vals {
		if strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return ""
}

func geocodeCacheKey(lat, lng float64) string {
	return fmt.Sprintf("%.4f,%.4f", lat, lng)
}

func (s *GeocodingService) getCached(key string) (string, bool) {
	s.cacheMu.Lock()
	defer s.cacheMu.Unlock()
	if s.cache == nil {
		return "", false
	}
	entry, ok := s.cache[key]
	if !ok {
		return "", false
	}
	if time.Now().After(entry.expiresAt) {
		delete(s.cache, key)
		return "", false
	}
	return entry.address, true
}

func (s *GeocodingService) putCached(key, addr string) {
	if addr == "" {
		return
	}
	s.cacheMu.Lock()
	defer s.cacheMu.Unlock()
	if s.cache == nil {
		s.cache = make(map[string]cachedAddress)
	}
	if len(s.cache) >= geocodeCacheMaxEntries {
		// Evict expired entries first; if still full, clear map to stay O(1) bounded.
		now := time.Now()
		for k, v := range s.cache {
			if now.After(v.expiresAt) {
				delete(s.cache, k)
			}
		}
		if len(s.cache) >= geocodeCacheMaxEntries {
			s.cache = make(map[string]cachedAddress)
		}
	}
	s.cache[key] = cachedAddress{
		address:   addr,
		expiresAt: time.Now().Add(geocodeCacheTTL),
	}
}

// ReverseGeocode returns the formatted address for (lat, lng), or "" when
// unavailable from both Google Geocoding and OpenStreetMap Nominatim.
func (s *GeocodingService) ReverseGeocode(ctx context.Context, lat, lng float64) string {
	key := geocodeCacheKey(lat, lng)
	if addr, ok := s.getCached(key); ok {
		return addr
	}

	if s.apiKey != "" {
		if addr := s.reverseGeocodeGoogle(ctx, lat, lng); addr != "" {
			s.putCached(key, addr)
			return addr
		}
	}

	if addr := s.reverseGeocodeNominatim(ctx, lat, lng); addr != "" {
		s.putCached(key, addr)
		return addr
	}
	return ""
}

func (s *GeocodingService) reverseGeocodeGoogle(ctx context.Context, lat, lng float64) string {
	base := s.googleBaseURL
	if base == "" {
		base = defaultGoogleGeocodeURL
	}
	q := url.Values{}
	q.Set("latlng", strconv.FormatFloat(lat, 'f', 6, 64)+","+strconv.FormatFloat(lng, 'f', 6, 64))
	q.Set("key", s.apiKey)
	q.Set("language", "id")
	reqURL := base + "?" + q.Encode()

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, reqURL, nil)
	if err != nil {
		log.Printf("[geocoding] google build request failed: %s", redactErr(err))
		return ""
	}

	resp, err := s.httpClient.Do(req)
	if err != nil {
		log.Printf("[geocoding] google request failed: %s", redactErr(err))
		return ""
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		log.Printf("[geocoding] google non-2xx status: %d", resp.StatusCode)
		return ""
	}

	var parsed geocodingResponse
	if err := json.NewDecoder(resp.Body).Decode(&parsed); err != nil {
		log.Printf("[geocoding] google decode failed: %v", err)
		return ""
	}

	if parsed.Status != "OK" || len(parsed.Results) == 0 {
		log.Printf("[geocoding] google no result: status=%s detail=%s", parsed.Status, parsed.ErrorMessage)
		return ""
	}

	return pickGoogleAddress(parsed.Results)
}

func (s *GeocodingService) reverseGeocodeNominatim(ctx context.Context, lat, lng float64) string {
	base := s.nominatimBaseURL
	if base == "" {
		base = defaultNominatimURL
	}

	// Respect Nominatim's 1 req/sec usage policy without blocking cancelled contexts.
	if s.nominatimMinGap > 0 {
		s.nominatimMu.Lock()
		wait := time.Until(s.lastNominatimCallAt.Add(s.nominatimMinGap))
		if wait > 0 {
			timer := time.NewTimer(wait)
			select {
			case <-ctx.Done():
				timer.Stop()
				s.nominatimMu.Unlock()
				return ""
			case <-timer.C:
			}
		}
		s.lastNominatimCallAt = time.Now()
		s.nominatimMu.Unlock()
	}

	q := url.Values{}
	q.Set("format", "jsonv2")
	q.Set("lat", strconv.FormatFloat(lat, 'f', 6, 64))
	q.Set("lon", strconv.FormatFloat(lng, 'f', 6, 64))
	q.Set("accept-language", "id")
	q.Set("zoom", "18")
	reqURL := base + "?" + q.Encode()

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, reqURL, nil)
	if err != nil {
		log.Printf("[geocoding] nominatim build request failed: %s", redactErr(err))
		return ""
	}
	req.Header.Set("User-Agent", nominatimUserAgent)

	resp, err := s.httpClient.Do(req)
	if err != nil {
		log.Printf("[geocoding] nominatim request failed: %s", redactErr(err))
		return ""
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		log.Printf("[geocoding] nominatim non-2xx status: %d", resp.StatusCode)
		return ""
	}

	var parsed nominatimResponse
	if err := json.NewDecoder(resp.Body).Decode(&parsed); err != nil {
		log.Printf("[geocoding] nominatim decode failed: %v", err)
		return ""
	}

	return formatNominatimAddress(parsed)
}
