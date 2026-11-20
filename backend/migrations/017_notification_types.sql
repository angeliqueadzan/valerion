-- ============================================================
-- Migration 017 - perluas guardian_notifications.type
--
-- Dipakai bersama oleh K-01 (FR-26) dan S-01 (FR-08): SATU file untuk dua
-- item. Jangan membuat migration kedua untuk constraint yang sama.
--
-- Alasan:
--   1. FR-26 butuh tipe 'monitoring_stopped' (Foreground Service FallGuard
--      dimatikan sistem operasi).
--   2. Bug terkonfirmasi: CHECK dari migration 006 hanya mengizinkan
--      ('sos','yellow_alert','missed_dose','low_battery'), sedangkan
--      voice_service.go menulis 'bantuan' -> INSERT selalu gagal dan
--      error-nya hanya di-log (guardian_notification_service.go).
--
-- Catatan: 'monitoring_stopped' = 18 karakter, kolom VARCHAR(20) -> cukup,
-- tidak perlu ALTER TYPE kolom.
--
-- Migration ini tidak bergantung pada GUC valerion.encryption_key dan tidak
-- menyentuh data: hanya mengganti satu CHECK constraint. Aman dijalankan
-- ulang (DROP ... IF EXISTS lalu ADD).
--
-- Do NOT run this migration until reviewed - ask the user to run it.
--
-- Apply (Izuku):
--   psql "$DATABASE_URL" -f backend/migrations/017_notification_types.sql
--
-- Sebelum apply, pastikan nama constraint-nya memang nama default Postgres
-- untuk CHECK inline (<table>_<column>_check). Bila hasil query ini berbeda,
-- sesuaikan nama di DROP CONSTRAINT di bawah sebelum menjalankan:
--   SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint
--    WHERE conrelid = 'guardian_notifications'::regclass AND contype = 'c';
--
-- Verifikasi setelah apply:
--   SELECT pg_get_constraintdef(oid) FROM pg_constraint
--    WHERE conrelid = 'guardian_notifications'::regclass
--      AND conname = 'guardian_notifications_type_check';
-- ============================================================

ALTER TABLE guardian_notifications
    DROP CONSTRAINT IF EXISTS guardian_notifications_type_check;

ALTER TABLE guardian_notifications
    ADD CONSTRAINT guardian_notifications_type_check
    CHECK (type IN (
        'sos',
        'yellow_alert',
        'missed_dose',
        'low_battery',
        'bantuan',
        'monitoring_stopped'
    ));
