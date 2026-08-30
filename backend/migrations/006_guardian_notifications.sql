-- ============================================================
-- Valerion Database Schema - Migration 006
-- Guardian notification inbox (Notifikasi tab).
--
-- Do NOT run this migration until reviewed — ask the user to run it.
-- ============================================================

CREATE TABLE IF NOT EXISTS guardian_notifications (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    guardian_id UUID NOT NULL REFERENCES users(id),
    hw_id       UUID NOT NULL REFERENCES heart_warrior_profiles(id) ON DELETE CASCADE,
    type        VARCHAR(20) NOT NULL CHECK (type IN ('sos', 'yellow_alert', 'missed_dose', 'low_battery')),
    title       VARCHAR(100) NOT NULL,
    detail      TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    read_at     TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_guardian_notifications_guardian
    ON guardian_notifications(guardian_id, created_at DESC);
