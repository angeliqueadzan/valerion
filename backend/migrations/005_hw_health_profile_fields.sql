-- ============================================================
-- Valerion Database Schema - Migration 005
-- Add fields for the Guardian-filled HW health data form
-- (age, primary diagnosis, home address as free text).
--
-- Full location pinning (saved_locations table, map) is a later task —
-- home_address here is plain text only.
--
-- Do NOT run this migration — ask the user to run it themselves.
-- ============================================================

ALTER TABLE heart_warrior_profiles
    ADD COLUMN IF NOT EXISTS age                INTEGER,
    ADD COLUMN IF NOT EXISTS primary_diagnosis   VARCHAR(100),
    ADD COLUMN IF NOT EXISTS home_address        TEXT;
