package handler

import (
	"testing"
	"time"
)

func TestFixedWindowLimiter(t *testing.T) {
	clock := time.Date(2026, 11, 15, 10, 0, 0, 0, time.UTC)
	l := newFixedWindowLimiter(3, time.Minute)
	l.now = func() time.Time { return clock }

	for i := 1; i <= 3; i++ {
		if !l.allow("user-a") {
			t.Fatalf("event %d within the limit was rejected", i)
		}
	}
	if l.allow("user-a") {
		t.Fatal("4th event in the same window was allowed")
	}

	// Keys are independent: one user's burst does not block another.
	if !l.allow("user-b") {
		t.Fatal("a different key was blocked by user-a's burst")
	}

	clock = clock.Add(59 * time.Second)
	if l.allow("user-a") {
		t.Fatal("still inside the window, must stay blocked")
	}

	clock = clock.Add(time.Second) // exactly one full window after the first event
	if !l.allow("user-a") {
		t.Fatal("a new window must allow events again")
	}
}

func TestFixedWindowLimiter_SweepsExpiredBuckets(t *testing.T) {
	clock := time.Date(2026, 11, 15, 10, 0, 0, 0, time.UTC)
	l := newFixedWindowLimiter(1, time.Minute)
	l.now = func() time.Time { return clock }

	for i := 0; i < 1100; i++ {
		l.allow(string(rune('a'+i%26)) + time.Duration(i).String())
	}
	clock = clock.Add(2 * time.Minute)
	l.allow("fresh")

	if n := len(l.buckets); n != 1 {
		t.Fatalf("expected expired buckets to be swept, %d remain", n)
	}
}
