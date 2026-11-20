-- ============================================================
-- Migration 019 — SOS/Yellow client_event_id dedupe + notified_at (S-4, keputusan 5e)
--
-- Disetujui Izuku 2026-11-22 dengan dua ketentuan wajib:
--   1. Unique index pada (heart_warrior_id, client_event_id), BUKAN
--      client_event_id saja — id satu pasien tidak pernah menelan alert
--      pasien lain, dan respons duplikat hanya pernah mengembalikan baris
--      milik pasien yang sama.
--   2. Kolom notified_at TIMESTAMPTZ NULL, diisi backend setelah fase dispatch
--      FCM + inbox selesai (best-effort). Perilaku duplikat:
--        - notified_at terisi  -> lewati FCM + inbox (sudah terkirim dulu)
--        - notified_at NULL    -> dispatch DIULANG (bias keselamatan:
--          notifikasi ganda lebih baik daripada SOS yang tidak sampai),
--          lalu notified_at diisi. Backend mencatat dua kategori log terpisah.
--
-- DEDUPE TANPA JENDELA WAKTU (keputusan (a)): client_event_id dibuat klien
-- SEKALI per alert logis dan dipakai ulang di semua retry (timeout, refresh
-- 401, flush antrean offline). Index ber-scoping id itu sendiri sudah
-- "berjendela" pada umur id; SOS baru selalu membawa id baru dan tidak pernah
-- tertelan.
--
-- IDEMPOTENT: semua statement IF NOT EXISTS — aman dijalankan ulang.
-- KOMPATIBEL: kolom nullable; klien lama (payload tanpa client_event_id)
-- menghasilkan NULL dan tidak ikut dedupe.
--
-- DIJALANKAN MANUAL oleh Izuku (agen tidak menjalankan migrasi). Langkah
-- persisnya ada di docs/laporan-semalam.md bagian "Migrasi 019".
-- ============================================================

ALTER TABLE emergency_alerts
    ADD COLUMN IF NOT EXISTS client_event_id TEXT;

ALTER TABLE emergency_alerts
    ADD COLUMN IF NOT EXISTS notified_at TIMESTAMPTZ;

-- Partial unique index: baris pra-019 dan klien lama (NULL) tidak pernah
-- berbenturan; baris berklien hanya unik per (pasien, id).
CREATE UNIQUE INDEX IF NOT EXISTS ux_emergency_alerts_patient_client_event
    ON emergency_alerts (heart_warrior_id, client_event_id)
    WHERE client_event_id IS NOT NULL;

-- Tidak ada backfill: baris lama sengaja NULL (di luar dedupe) dan notified_at
-- NULL berarti "belum pernah diproses dispatch" — baris lama yang masih aktif
-- akan di-rescue dispatch oleh logika duplikat bila klien baru mengirim ulang
-- dengan id.
