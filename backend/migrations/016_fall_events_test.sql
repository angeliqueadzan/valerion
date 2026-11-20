-- Bab 4 evaluation harness: test-mode SOS trials.
--
-- A client sending is_test=true writes here instead of fall_events and sends
-- no FCM, so a 58-trial sensitivity/FPR run never wakes a real Guardian or
-- pollutes production alert analytics.
--
-- Gating is enforced in code, not SQL: EmergencyService.TriggerSOS rejects
-- is_test unless the caller's user_id is listed in TEST_SOS_USER_IDS. The
-- allowlist ships in the same change as this table — without it the flag
-- would let any account disable the Guardian alert.
CREATE TABLE IF NOT EXISTS fall_events_test (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    heart_warrior_id UUID NOT NULL REFERENCES heart_warrior_profiles(id) ON DELETE CASCADE,
    latitude         DOUBLE PRECISION,
    longitude        DOUBLE PRECISION,
    battery_level    INTEGER,
    trial_label      TEXT,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_fall_events_test_hw
    ON fall_events_test(heart_warrior_id, created_at DESC);
