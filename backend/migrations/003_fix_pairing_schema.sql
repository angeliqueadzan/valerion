-- ============================================================
-- Valerion Database Schema - Migration 003
-- Fix pairing schema: replace the caregiver_links junction table with a
-- guardian_id FK directly on heart_warrior_profiles.
--
-- Rationale: one Heart Warrior has exactly one Guardian. A junction table
-- implies many-to-many, which is not the intended design.
--
-- IMPORTANT: Do NOT run this migration until the data migration step (2)
-- has been verified against a backup. Review the row counts before and
-- after running step 2, then confirm before letting step 3 drop the table.
-- ============================================================

-- 1. Add guardian_id FK + pairing metadata directly on heart_warrior_profiles.
--    guardian_id references users(id) directly (not guardian_profiles.id) so
--    that guardian-lookup code (FCM token, alerts) can join straight to users
--    without an extra guardian_profiles hop.
ALTER TABLE heart_warrior_profiles
    ADD COLUMN IF NOT EXISTS guardian_id   UUID REFERENCES users(id),
    ADD COLUMN IF NOT EXISTS pairing_code  VARCHAR(10),
    ADD COLUMN IF NOT EXISTS paired_at     TIMESTAMPTZ;

-- 2. Migrate existing data from caregiver_links into the new columns.
--    Only rows that have actually been claimed (guardian_id IS NOT NULL)
--    carry a paired Guardian; unclaimed rows only had a pairing_code.
UPDATE heart_warrior_profiles hp
SET guardian_id  = gp.user_id,
    pairing_code = cl.pairing_code,
    paired_at    = cl.paired_at
FROM caregiver_links cl
JOIN guardian_profiles gp ON gp.id = cl.guardian_id
WHERE cl.heart_warrior_id = hp.id
  AND cl.status = 'active'
  AND cl.guardian_id IS NOT NULL;

UPDATE heart_warrior_profiles hp
SET pairing_code = cl.pairing_code
FROM caregiver_links cl
WHERE cl.heart_warrior_id = hp.id
  AND cl.status = 'active'
  AND cl.guardian_id IS NULL
  AND hp.guardian_id IS NULL;

-- 3. Drop the old junction table.
DROP TABLE IF EXISTS caregiver_links;

-- INDEXES
CREATE INDEX IF NOT EXISTS idx_hw_guardian_id  ON heart_warrior_profiles(guardian_id);
CREATE INDEX IF NOT EXISTS idx_hw_pairing_code ON heart_warrior_profiles(pairing_code);
