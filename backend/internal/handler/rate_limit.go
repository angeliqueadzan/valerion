package handler

import (
	"sync"
	"time"
)

// fixedWindowLimiter allows at most `limit` events per key per `window`.
//
// Standard library only: golang.org/x/time/rate is merely an indirect
// dependency of this module, and a per-key fixed window is ~30 lines.
// In-memory and per-process — enough for this single-instance backend; it is
// a brake against abuse of one endpoint, not a distributed quota.
//
// State lives in the struct (injected into the handler), never in a package
// variable. Safe for concurrent use.
type fixedWindowLimiter struct {
	limit  int
	window time.Duration
	now    func() time.Time // injected for tests

	mu      sync.Mutex
	buckets map[string]*limiterBucket
}

type limiterBucket struct {
	windowStart time.Time
	count       int
}

func newFixedWindowLimiter(limit int, window time.Duration) *fixedWindowLimiter {
	return &fixedWindowLimiter{
		limit:   limit,
		window:  window,
		now:     time.Now,
		buckets: map[string]*limiterBucket{},
	}
}

// allow records one event for key and reports whether it is within the limit.
// O(1) amortised; expired buckets are swept when the map grows, so memory
// stays bounded by the number of keys active within one window.
func (l *fixedWindowLimiter) allow(key string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()

	now := l.now()
	if len(l.buckets) > 1024 {
		for k, b := range l.buckets {
			if now.Sub(b.windowStart) >= l.window {
				delete(l.buckets, k)
			}
		}
	}

	b, ok := l.buckets[key]
	if !ok || now.Sub(b.windowStart) >= l.window {
		l.buckets[key] = &limiterBucket{windowStart: now, count: 1}
		return true
	}
	if b.count >= l.limit {
		return false
	}
	b.count++
	return true
}
