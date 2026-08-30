-- ============================================================
-- Valerion Database Schema - Migration 009
-- Guardian-managed reference locations (Home/Office/Hospital/Custom)
-- shown as markers on the Guardian map view. Purely visual context —
-- no geofencing, no enter/leave notifications (see AGENTS.md <locations>).
--
-- hw_id references users(id), matching hw_locations (migration 007),
-- not heart_warrior_profiles(id) — both tables key off the HW's own
-- user row so they can be joined/queried the same way.
--
-- Do NOT run this migration until reviewed — ask the user to run it.
-- ============================================================

CREATE TABLE IF NOT EXISTS saved_locations (
    id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    hw_id                  UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name                   VARCHAR(100) NOT NULL,
    category               VARCHAR(20) NOT NULL
        CHECK (category IN ('home', 'office', 'hospital', 'custom')),
    latitude               DOUBLE PRECISION NOT NULL,
    longitude              DOUBLE PRECISION NOT NULL,
    created_by_guardian_id UUID NOT NULL REFERENCES users(id),
    created_at             TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_saved_locations_hw
    ON saved_locations(hw_id, category);
