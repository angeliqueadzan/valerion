-- ============================================================
-- Migration 013 — comorbidities/allergies columns
--
-- Rationale: hw_health_form_screen.dart (Guardian "Edit Data Kesehatan")
-- has always collected comorbidities and allergies and sent them in the
-- PUT /heart-warrior/profile body, but heart_warrior_profiles never had
-- columns for them and UpdateHeartWarriorProfileRequest never declared the
-- fields — Gin's ShouldBindJSON silently drops unknown JSON fields, so this
-- data was lost on every submit with no error surfaced to the Guardian.
-- Medical context: a lost allergy entry is a patient-safety gap, not just a
-- UI bug. See reports-history/audit/2026-10-13_22-42_code-audit-fix-plan.md
-- (discovered 2026-10-16 while building the Edit Data Kesehatan feature).
--
-- TEXT[] matches the existing array-column convention already used by
-- medication_schedules.times (migration 000) — not a new pattern.
--
-- ACTION FOR OWNER: review, then apply manually.
--   psql "$DATABASE_URL" -f backend/migrations/013_hw_comorbidities_allergies.sql
-- IF NOT EXISTS / DEFAULT '{}' make this safe on a database that already has
-- HW rows — existing rows get an empty array, not NULL.
-- ============================================================

ALTER TABLE heart_warrior_profiles
    ADD COLUMN IF NOT EXISTS comorbidities TEXT[] NOT NULL DEFAULT '{}',
    ADD COLUMN IF NOT EXISTS allergies     TEXT[] NOT NULL DEFAULT '{}';
