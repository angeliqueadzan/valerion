-- ============================================================
-- Migration 015 — pairing code expiry (closes D4, CLAUDE.md section 12)
--
-- D4: pairing_code had no expiry, so a code overheard or leaked stayed
-- redeemable forever. Adds an expiry timestamp set whenever a code is
-- (re)generated (service.PairingService.GetOrCreateMyCode) and enforced
-- at redemption time (service.PairingService.LinkGuardian).
--
-- Rows written before this migration have pairing_code set but this
-- column NULL — LinkGuardian's "> NOW()" check treats NULL as not
-- valid (SQL NULL comparison is unknown/false), so pre-existing codes
-- are implicitly expired and the Heart Warrior must regenerate one via
-- GET /pairing/my-code. This is intentional: those codes were issued
-- under the old no-expiry contract and should not be trusted as-is.
-- ============================================================

ALTER TABLE heart_warrior_profiles
    ADD COLUMN IF NOT EXISTS pairing_code_expires_at TIMESTAMPTZ;
