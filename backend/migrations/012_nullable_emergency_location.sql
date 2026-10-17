-- ============================================================
-- Migration 012 — nullable emergency location
--
-- Rationale: emergency_alerts.latitude/longitude and fall_events.latitude/
-- longitude were NOT NULL DEFAULT 0. When a client (HW app) had no GPS fix
-- yet, it defaulted to (0,0) and sent that as if it were a real position —
-- the Guardian would then see a pin in the Gulf of Guinea during a DARURAT
-- alert instead of "location unavailable". This made a missing fix
-- indistinguishable from a real coordinate.
--
-- Fix (reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md, item
-- B3, Opsi B approved 2026-10-15): the backend now accepts a GPS-less SOS
-- rather than rejecting it outright (rejecting would be worse — a missed
-- DARURAT alert is worse than one without a pin), so the column must be able
-- to honestly store "no location" as NULL.
--
-- yellow_alert_logs.latitude/longitude are already nullable (migration 000) —
-- not touched here.
--
-- ACTION FOR OWNER: review, then apply manually. Not run automatically by
-- this session (AGENTS.md <database>: migrations are Izuku's to execute).
--   psql "$DATABASE_URL" -f backend/migrations/012_nullable_emergency_location.sql
-- or, if using the repo's migration runner with RUN_MIGRATIONS=true, it will
-- be picked up on next boot alongside the others.
-- ============================================================

ALTER TABLE emergency_alerts
    ALTER COLUMN latitude DROP NOT NULL,
    ALTER COLUMN latitude DROP DEFAULT,
    ALTER COLUMN longitude DROP NOT NULL,
    ALTER COLUMN longitude DROP DEFAULT;

ALTER TABLE fall_events
    ALTER COLUMN latitude DROP NOT NULL,
    ALTER COLUMN latitude DROP DEFAULT,
    ALTER COLUMN longitude DROP NOT NULL,
    ALTER COLUMN longitude DROP DEFAULT;
