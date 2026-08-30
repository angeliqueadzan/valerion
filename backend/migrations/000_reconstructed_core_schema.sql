-- ============================================================
-- Valerion Database Schema - Migration 000 (RECONSTRUCTED)
--
-- The original migrations 001 and 002 were LOST in the data-loss incident and
-- were not recovered. This file reconstructs the core 3NF schema they must have
-- created, inferred from the recovered services, handlers, and migrations
-- 003/005-010. Every statement is IF NOT EXISTS / ADD COLUMN IF NOT EXISTS so
-- it is non-destructive.
--
-- ACTION FOR OWNER: if the real 001/002 are ever recovered, reconcile this file
-- with them (column types, constraints, seed data) and delete whichever is
-- redundant. Do NOT run this against a database that already has the real
-- schema without reviewing it first.
--
-- Tables here are written in their POST-migration-003/005 shape (guardian_id,
-- pairing_code, age, primary_diagnosis, home_address already present) so the
-- chain 000 -> 003 -> 005 -> ... applies cleanly on a fresh database.
-- ============================================================

CREATE EXTENSION IF NOT EXISTS "pgcrypto";  -- gen_random_uuid()

-- --- users --------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS users (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    phone_number VARCHAR(20) NOT NULL UNIQUE,
    firebase_uid VARCHAR(128),
    role         VARCHAR(20) CHECK (role IN ('heart_warrior', 'guardian')),
    fcm_token    TEXT,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- --- guardian_profiles ------------------------------------------------------
CREATE TABLE IF NOT EXISTS guardian_profiles (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    UUID NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,
    full_name  VARCHAR(100) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- --- heart_warrior_profiles ----------------------------------------------------
-- guardian_id / pairing_code / paired_at come from migration 003;
-- age / primary_diagnosis / home_address from migration 005. Included here so a
-- fresh database is consistent before those ALTERs run (they are IF NOT EXISTS).
CREATE TABLE IF NOT EXISTS heart_warrior_profiles (
    id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id           UUID NOT NULL UNIQUE REFERENCES users(id) ON DELETE CASCADE,
    full_name         VARCHAR(100) NOT NULL,
    guardian_id       UUID REFERENCES users(id),
    pairing_code      VARCHAR(10),
    paired_at         TIMESTAMPTZ,
    age               INTEGER,
    primary_diagnosis VARCHAR(100),
    home_address      TEXT,
    created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_hw_guardian_id  ON heart_warrior_profiles(guardian_id);
CREATE INDEX IF NOT EXISTS idx_hw_pairing_code ON heart_warrior_profiles(pairing_code);

-- --- caregiver_links (LEGACY STUB) -----------------------------------------
-- Migration 003 runs `UPDATE heart_warrior_profiles ... FROM caregiver_links`
-- and then `DROP TABLE IF EXISTS caregiver_links`. On a fresh database that
-- table never existed, so 003's UPDATE would error on a missing relation. This
-- empty stub lets 003 run (its UPDATEs touch 0 rows) and then drop it.
CREATE TABLE IF NOT EXISTS caregiver_links (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    heart_warrior_id UUID,
    guardian_id      UUID,
    pairing_code     VARCHAR(10),
    status           VARCHAR(20),
    paired_at        TIMESTAMPTZ
);

-- --- medication_schedules ----------------------------------------------------
CREATE TABLE IF NOT EXISTS medication_schedules (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    heart_warrior_id UUID NOT NULL REFERENCES heart_warrior_profiles(id) ON DELETE CASCADE,
    medication_name  VARCHAR(120) NOT NULL,
    dose             VARCHAR(60) NOT NULL,
    times            TEXT[] NOT NULL DEFAULT '{}',
    meal_timing      VARCHAR(20) NOT NULL DEFAULT 'anytime'
        CHECK (meal_timing IN ('before_meal', 'after_meal', 'with_meal', 'anytime')),
    fall_risk_level  VARCHAR(10) NOT NULL DEFAULT 'none'
        CHECK (fall_risk_level IN ('none', 'low', 'medium', 'high')),
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_med_schedules_hw ON medication_schedules(heart_warrior_id);

-- --- medication_adherence_records ------------------------------------------
CREATE TABLE IF NOT EXISTS medication_adherence_records (
    id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    medication_schedule_id UUID NOT NULL REFERENCES medication_schedules(id) ON DELETE CASCADE,
    status                 VARCHAR(10) NOT NULL CHECK (status IN ('on_time', 'late', 'missed')),
    scheduled_for          TIMESTAMPTZ NOT NULL,
    recorded_at            TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_adherence_schedule ON medication_adherence_records(medication_schedule_id, scheduled_for DESC);

-- --- emergency_alerts -------------------------------------------------------
-- alert_level ENUM('yellow','red') and symptom_reported per AGENTS.md <database>.
CREATE TABLE IF NOT EXISTS emergency_alerts (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    heart_warrior_id UUID NOT NULL REFERENCES heart_warrior_profiles(id) ON DELETE CASCADE,
    alert_type       VARCHAR(30) NOT NULL
        CHECK (alert_type IN ('sos_manual', 'sos_auto_voice', 'fall_detected', 'yellow_alert')),
    alert_level      VARCHAR(10) NOT NULL CHECK (alert_level IN ('yellow', 'red')),
    latitude         DOUBLE PRECISION NOT NULL DEFAULT 0,
    longitude        DOUBLE PRECISION NOT NULL DEFAULT 0,
    status           VARCHAR(20) NOT NULL DEFAULT 'active'
        CHECK (status IN ('active', 'acknowledged', 'resolved')),
    symptom_reported TEXT,
    battery_level    INTEGER,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_emergency_alerts_hw ON emergency_alerts(heart_warrior_id, created_at DESC);

-- --- yellow_alert_logs ----------------------------------------------------
-- Separate append-only log for the Guardian Aktivitas feed. `symptoms` holds
-- the STT transcript (recovered guardian_activity_service reads COALESCE(symptoms,'')).
CREATE TABLE IF NOT EXISTS yellow_alert_logs (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    heart_warrior_id UUID NOT NULL REFERENCES heart_warrior_profiles(id) ON DELETE CASCADE,
    symptoms         TEXT,
    trigger_source   VARCHAR(10) NOT NULL DEFAULT 'voice' CHECK (trigger_source IN ('button', 'voice')),
    latitude         DOUBLE PRECISION,
    longitude        DOUBLE PRECISION,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_yellow_alert_logs_hw ON yellow_alert_logs(heart_warrior_id, created_at DESC);

-- --- fall_events ---------------------------------------------------------
-- Written only after a CONFIRMED fall (countdown expired, not cancelled) —
-- AGENTS.md <database> / <sos-flow>. A cancelled fall goes to fall_cancellations
-- (migration 008) instead.
CREATE TABLE IF NOT EXISTS fall_events (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    heart_warrior_id UUID NOT NULL REFERENCES heart_warrior_profiles(id) ON DELETE CASCADE,
    latitude         DOUBLE PRECISION NOT NULL DEFAULT 0,
    longitude        DOUBLE PRECISION NOT NULL DEFAULT 0,
    battery_level    INTEGER,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_fall_events_hw ON fall_events(heart_warrior_id, created_at DESC);

-- --- voice_command_logs -------------------------------------------------
-- confidence_score is created here (dead on arrival) purely so migration 010's
-- `DROP COLUMN IF EXISTS confidence_score` has something to drop, matching the
-- original 001 behaviour described in 010's header comment.
CREATE TABLE IF NOT EXISTS voice_command_logs (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    heart_warrior_id UUID REFERENCES heart_warrior_profiles(id) ON DELETE SET NULL,
    transcript       TEXT NOT NULL,
    intent           VARCHAR(20) NOT NULL
        CHECK (intent IN ('DARURAT', 'OBAT', 'BANTUAN', 'TIDAK_DIKENAL', 'GEJALA')),
    action           VARCHAR(40) NOT NULL DEFAULT '',
    confidence_score DOUBLE PRECISION,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_voice_command_logs_hw ON voice_command_logs(heart_warrior_id, created_at DESC);
