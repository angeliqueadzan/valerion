-- ============================================================
-- Valerion Database Schema - Migration 011
-- Adds the Heart Warrior's latest battery level to hw_locations so the
-- Guardian dashboard can show the HW's battery (not the Guardian's own).
-- Sent together with the GPS position by the FallGuard foreground service.
--
-- NULL means "never reported" (distinct from a real 0%).
--
-- Do NOT run this migration until reviewed — ask the user to run it.
-- ============================================================

ALTER TABLE hw_locations
  ADD COLUMN IF NOT EXISTS battery_level SMALLINT
    CONSTRAINT hw_locations_battery_level_range
    CHECK (battery_level IS NULL OR battery_level BETWEEN 0 AND 100);
