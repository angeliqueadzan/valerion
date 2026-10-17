-- ============================================================
-- Migration 014 — encrypt health-sensitive columns at rest (NFR-05)
--
-- Proposal NFR-05: "Data sensitif (NIK, diagnosis, daftar obat) terenkripsi
-- AES-256 via pgcrypto." Currently these columns are plain VARCHAR/TEXT/
-- TEXT[] — this migration converts them to bytea holding
-- pgp_sym_encrypt(...) output (pgcrypto's symmetric cipher, AES-256 by
-- default for pgp_sym_encrypt). NIK itself is not in scope — there is no
-- NIK column anywhere in this schema; it was apparently never collected.
--
-- Scope decided with Izuku 2026-10-16: beyond the NFR-05 literal text
-- (diagnosis, daftar obat), also comorbidities/allergies/home_address —
-- equally sensitive health/location data for a vulnerable elderly patient,
-- even though not named explicitly in the NFR-05 sentence.
--
-- Array columns (comorbidities, allergies) cannot go through
-- pgp_sym_encrypt directly (it takes text/bytea, not text[]), so they are
-- JSON-encoded first via array_to_json(...)::text, then encrypted as one
-- blob. The Go side decrypts and json.Unmarshal's back into []string —
-- see internal/service/profile_service.go.
--
-- Key handling: this file references current_setting('valerion.encryption_key')
-- — a Postgres SESSION variable, NOT a psql CLI meta-command. An earlier
-- version of this migration used psql's `\set`, which only works inside the
-- literal `psql` command-line client — it breaks with a syntax error in any
-- GUI tool/other SQL client that sends the file as plain SQL (which is what
-- happened). SET works in any standard SQL client. The real key is NEVER
-- written into this tracked file — you type it directly into your SQL
-- tool's input for one session only, right before running the rest below.
--
-- ACTION FOR OWNER — run these as ONE session (same connection/query window,
-- do not disconnect between the two steps — the SET only lasts for that one
-- session):
--
--   1. First, run this on its own, with your real key typed in directly
--      (never save this line to any file):
--
--        SET valerion.encryption_key = 'paste-your-real-ENCRYPTION_KEY-value-here';
--
--   2. Then, in the SAME session, run everything below this comment block
--      (the ALTER TABLE statements).
--
--   3. Verify: SELECT primary_diagnosis FROM heart_warrior_profiles LIMIT 1;
--      — must show a bytea value (e.g. \x...), not readable text.
--
-- If your tool is the actual psql CLI and you'd rather pull the key from
-- your shell environment instead of typing it into the query window, you
-- can do that outside this file instead:
--   psql "$DATABASE_URL" -c "SET valerion.encryption_key = '$ENCRYPTION_KEY';" \
--        -f backend/migrations/014_encrypt_health_columns.sql
-- (requires ENCRYPTION_KEY already exported in that shell).
-- ============================================================

-- comorbidities/allergies carry DEFAULT '{}' (a text[] literal) from
-- migration 013 — Postgres tries to auto-cast that default to the new
-- bytea type when you ALTER COLUMN ... TYPE, and text[] has no automatic
-- cast to bytea, so that fails with "default ... cannot be cast
-- automatically to type bytea". Drop the default first; the Go side
-- (ProfileService.CreateHeartWarriorProfile) now inserts an explicit
-- encrypted empty array for a newly created HW instead of relying on a
-- DB-level default — a DEFAULT expression can't call
-- current_setting('valerion.encryption_key') anyway, since that GUC is
-- only ever set in this one-off migration session, not in the Go app's
-- normal connections.
ALTER TABLE heart_warrior_profiles
    ALTER COLUMN comorbidities DROP DEFAULT,
    ALTER COLUMN allergies DROP DEFAULT;

ALTER TABLE heart_warrior_profiles
    ALTER COLUMN primary_diagnosis TYPE bytea
        USING pgp_sym_encrypt(primary_diagnosis, current_setting('valerion.encryption_key')),
    ALTER COLUMN home_address TYPE bytea
        USING pgp_sym_encrypt(home_address, current_setting('valerion.encryption_key')),
    ALTER COLUMN comorbidities TYPE bytea
        USING pgp_sym_encrypt(array_to_json(comorbidities)::text, current_setting('valerion.encryption_key')),
    ALTER COLUMN allergies TYPE bytea
        USING pgp_sym_encrypt(array_to_json(allergies)::text, current_setting('valerion.encryption_key'));

ALTER TABLE medication_schedules
    ALTER COLUMN medication_name TYPE bytea
        USING pgp_sym_encrypt(medication_name, current_setting('valerion.encryption_key')),
    ALTER COLUMN dose TYPE bytea
        USING pgp_sym_encrypt(dose, current_setting('valerion.encryption_key'));
