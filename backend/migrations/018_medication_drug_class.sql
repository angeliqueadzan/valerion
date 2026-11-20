-- ============================================================
-- Migration 018 - atribut golongan obat pada jadwal (FR-09, D5)
--
-- FR-09 mensyaratkan atribut "golongan" pada jadwal pengobatan.
-- Nilainya TEKS BEBAS opsional: tidak ada enum/taksonomi klinis yang
-- dikarang (keputusan D5, 2026-11-15).
--
-- Tipe kolom BYTEA (bukan TEXT) supaya konsisten dengan migration 014:
-- medication_name dan dose sudah pgp_sym_encrypt(...). Kolom baru ini
-- diisi pgp_sym_encrypt(NULLIF($n,''), key) oleh Go, jadi tidak butuh
-- GUC current_setting('valerion.encryption_key') seperti 014 - file ini
-- AMAN dijalankan oleh runner (tidak bergantung pada session variable).
--
-- NULL = tidak diisi (semua baris lama). Tidak ada backfill.
-- Tidak ada DEFAULT: nilai terenkripsi tidak bisa diekspresikan sebagai
-- DEFAULT tanpa key.
--
-- Dampak ke kode lama: backend versi sebelumnya mengabaikan kolom ini,
-- jadi kolom boleh ada lebih dulu. Urutan deploy yang aman: apply 018,
-- baru rilis backend yang menulis/membacanya (backend baru pada DB lama
-- akan gagal dengan "column does not exist").
--
-- Rollback (hanya bila benar-benar perlu; menghapus data golongan):
--   ALTER TABLE medication_schedules DROP COLUMN IF EXISTS drug_class;
--
-- Do NOT run this migration until reviewed - ask the user to run it.
--
-- Apply (Izuku):
--   psql "$DATABASE_URL" -f backend/migrations/018_medication_drug_class.sql
--
-- Verifikasi setelah apply:
--   SELECT column_name, data_type, is_nullable
--     FROM information_schema.columns
--    WHERE table_name = 'medication_schedules'
--      AND column_name = 'drug_class';
--   -- harus: drug_class | bytea | YES
-- ============================================================

ALTER TABLE medication_schedules
    ADD COLUMN IF NOT EXISTS drug_class BYTEA;

COMMENT ON COLUMN medication_schedules.drug_class IS
    'Golongan obat, teks bebas opsional (FR-09). Disimpan terenkripsi pgp_sym_encrypt, lihat migration 014.';
