# Runbook Migrasi 019 — `019_sos_client_event_id.sql`

> Dedupe SOS/Yellow berbasis `client_event_id` + aturan rescue `notified_at`.
> **Agen tidak menjalankan migrasi ini** — eksekusi manual oleh Izuku sesuai
> langkah di bawah. Semua statement di file migrasi idempotent (aman diulang),
> TAPI urutan terhadap deploy backend WAJIB: **migrasi dulu, backend baru
> kemudian** (backend baru mengirim kolom `client_event_id` pada INSERT — di
> atas DB tanpa 019 setiap SOS/Yellow ber-id gagal 500; fail loudly, bukan
> salah simpan; SOS tertahan ditampung antrean offline klien dan meng-flush
> sendiri setelah migrasi).

## 0. Prasyarat

- Tag `freeze-pra-pengukuran` ada di working tree (kode bekukan pra-pengukuran).
- `backend/migrations/019_sos_client_event_id.sql` ada di commit ini.
- Akses SQL tool ke **database yang sama** dengan `DATABASE_URL` backend
  (lihat `backend/.env`).

## 1. Backup database

```bash
# Ganti $DATABASE_URL sesuai lingkungan (dev dulu, produksi kemudian).
pg_dump "$DATABASE_URL" -Fc -f backup-pra-019-$(date +%Y%m%d-%H%M).dump
# Verifikasi dump tidak kosong:
pg_restore --list backup-pra-019-*.dump | head
```

Simpan file `.dump` di luar repo. Rollback bergantung pada dump ini (ALTER
TYPE tidak ada di 019, tapi kolom/index baru tetap perlu dijatuhkan manual —
lihat langkah rollback).

## 2. Jalankan migrasi 019

Buka SQL tool → jalankan isi `backend/migrations/019_sos_client_event_id.sql`
apa adanya. Isinya tiga statement idempotent:

1. `ADD COLUMN IF NOT EXISTS client_event_id TEXT`
2. `ADD COLUMN IF NOT EXISTS notified_at TIMESTAMPTZ`
3. `CREATE UNIQUE INDEX IF NOT EXISTS ux_emergency_alerts_patient_client_event
   ON emergency_alerts (heart_warrior_id, client_event_id)
   WHERE client_event_id IS NOT NULL`

Tidak ada backfill; tidak ada perubahan pada baris lama (NULL = di luar dedupe).

## 3. Verifikasi kolom dan indeks

```sql
-- Harus mengembalikan 2 baris:
SELECT column_name FROM information_schema.columns
 WHERE table_name = 'emergency_alerts'
   AND column_name IN ('client_event_id', 'notified_at');

-- Harus mengembalikan 1 baris:
SELECT indexname FROM pg_indexes
 WHERE indexname = 'ux_emergency_alerts_patient_client_event';

-- Harus mengembalikan definisi partial index yang benar:
SELECT indexdef FROM pg_indexes
 WHERE indexname = 'ux_emergency_alerts_patient_client_event';
-- indexdef wajib memuat: USING btree (heart_warrior_id, client_event_id)
-- dan WHERE client_event_id IS NOT NULL
```

## 4. Deploy backend

Deploy backend versi tag `freeze-pra-pengukuran` (atau lebih baru) ke
lingkungan target. Backend lama yang masih berjalan SETELAH migrasi tetap
aman (kolom baru dibiarkan NULL oleh kode lama).

## 5. Smoke test SOS — dedupe aktif

Prasyarat: akun HW ada di `TEST_SOS_USER_IDS` backend; Guardian TIDAK perlu
(walau terhubung, `is_test` sengaja tidak mengirim FCM).

1. Dari app HW (atau `curl` dengan JWT HW), kirim SOS uji **dua kali dengan
   `client_event_id` SAMA**:
   ```bash
   curl -X POST "$BASE_URL/api/v1/emergency/sos" \
     -H "Authorization: Bearer $HW_JWT" -H "Content-Type: application/json" \
     -d '{"is_test":true,"source":"sos_manual","client_event_id":"smoke-019-1"}'
   # ulangi persis perintah yang sama (id sama)
   ```
2. Verifikasi DB — **harus satu baris** dan `notified_at` terisi:
   ```sql
   SELECT COUNT(*) FROM emergency_alerts
    WHERE client_event_id = 'smoke-019-1';          -- = 1
   SELECT notified_at IS NOT NULL
    FROM emergency_alerts WHERE client_event_id = 'smoke-019-1';  -- = true
   ```
3. Verifikasi rescue (opsional, bias keselamatan): kosongkan `notified_at`
   baris itu lalu kirim ulang id sama → dispatcher berjalan lagi (cek log
   kategori `sos_duplicate_unnotified`), baris tetap satu, `notified_at`
   terisi kembali:
   ```sql
   UPDATE emergency_alerts SET notified_at = NULL
    WHERE client_event_id = 'smoke-019-1';
   ```
4. Verifikasi isolasi pasien: pasien berbeda mengirim id SAMA → dua baris
   (id satu pasien tidak menelan pasien lain).

## 6. Langkah rollback

Hanya jika ada masalah setelah deploy (bukan karena migrasi gagal jalan):

1. Turunkan versi backend ke commit sebelum 5e (kode lama menulis plaintext —
   kolom `client_event_id`/`notified_at` diabaikan kode lama; INSERT lama
   menyertakan daftar kolom lama sehingga tetap valid).
2. Jika perlu menjatuhkan objek 019 (hanya saat benar-benar diperlukan):
   ```sql
   DROP INDEX IF EXISTS ux_emergency_alerts_patient_client_event;
   ALTER TABLE emergency_alerts DROP COLUMN IF EXISTS notified_at;
   ALTER TABLE emergency_alerts DROP COLUMN IF EXISTS client_event_id;
   ```
   **Peringatan:** menjatuhkan kolom membuang data `notified_at` (status
   dispatch) — pastikan dump dari langkah 1 ada sebelum melakukannya.
3. Restore dari dump hanya sebagai upaya terakhir:
   `pg_restore --clean --dbname "$DATABASE_URL" backup-pra-019-*.dump`
   — ini mengembalikan seluruh DB ke titik backup, bukan hanya tabel
   emergency.
