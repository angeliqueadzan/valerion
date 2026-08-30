-- ============================================================
-- Valerion Database Schema - Migration 007
-- Latest known GPS position per Heart Warrior, written by the FallGuard
-- foreground service every 1-5 minutes.
--
-- One row per HW (PRIMARY KEY on hw_id) — this is a "latest position"
-- table, not a location history log.
--
-- Do NOT run this migration until reviewed — ask the user to run it.
-- ============================================================

CREATE TABLE IF NOT EXISTS hw_locations (
    hw_id      UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    latitude   DOUBLE PRECISION NOT NULL,
    longitude  DOUBLE PRECISION NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
