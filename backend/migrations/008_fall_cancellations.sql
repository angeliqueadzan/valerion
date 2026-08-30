-- ============================================================
-- Valerion Database Schema - Migration 008
-- Logs a fall detection that HW dismissed ("SAYA BAIK-BAIK SAJA") before
-- SOS was sent, purely so Guardian's Aktivitas tab can show it happened.
--
-- Deliberately a separate table from emergency_alerts (the fall_events
-- table in AGENT.md's <database> spec), not a `cancelled` flag on it.
-- AGENT.md documents fall_events as "written after confirmed fall
-- (countdown expired, no cancel)" — a cancelled fall is explicitly meant
-- to leave no row there. This table exists alongside that rule, not in
-- place of it: it is a purely informational log for the Guardian activity
-- feed, outside the SOS/emergency pipeline entirely.
--
-- Do NOT run this migration until reviewed — ask the user to run it.
-- ============================================================

CREATE TABLE IF NOT EXISTS fall_cancellations (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    heart_warrior_id UUID NOT NULL REFERENCES heart_warrior_profiles(id) ON DELETE CASCADE,
    detected_at      TIMESTAMPTZ NOT NULL,
    cancelled_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_fall_cancellations_hw
    ON fall_cancellations(heart_warrior_id, cancelled_at DESC);
