# Desain S-1 — Enkripsi Kolom Transkrip Suara & Gejala (draf, TANPA kode/migrasi)

> Item 7 (2026-11-22): dokumen desain saja, sesuai instruksi. Migrasi dan kode
> menyusul setelah disetujui Izuku. Mengikuti pola migrasi 014 yang sudah
> terbukti di lapangan (kolom → bytea pgp_sym_encrypt, kunci via
> `ENCRYPTION_KEY` yang diinjeksi service).

## 1. Kolom terdampak

| Kolom | Penulis | Pembaca saat ini | Kategori data |
|---|---|---|---|
| `voice_command_logs.transcript` (000, TEXT NOT NULL) | `voice_service.go::logCommand` (tiap POST /voice/process) | **tidak ada endpoint read** — data evaluasi/audit Bab 4 (diakses via SQL manual) | transkrip suara; bisa memuat keluhan kesehatan |
| `yellow_alert_logs.symptoms` (000, TEXT) | `emergency_service.go::TriggerYellowAlert` | `guardian_activity_service.go::GetActivityLog` (lini masa Guardian, COALESCE(symptoms,'')) | keluhan gejala pra-sinkop |
| `emergency_alerts.symptom_reported` (000; nullable sejak 012) | `TriggerYellowAlert` | `GetAlerts` via `emergencyAlertColumns`; masuk respons Guardian | ringkasan gejala |

Tidak terdampak: `guardian_notifications.detail` (ringkasan 200 karakter —
bisa memuat potongan gejala; disarankan tetap plaintext karena ringkas dan
dibaca di UI; catat sebagai risiko sisa kecil), payload FCM (transien, bukan
at-rest), dan `fall_events*` (tanpa teks).

## 2. Pola migrasi (menyalin 014 persis)

1. Kolom `ALTER COLUMN ... TYPE bytea USING pgp_sym_encrypt(<col>, current_setting('valerion.encryption_key'))` — konversi in-place, satu sesi:
   `SET valerion.encryption_key = '<nilai ENCRYPTION_KEY yang sama dengan 014>'`
   lalu ALTER (jangan disimpan ke file).
2. Tidak perlu mengubah DEFAULT/NOT NULL (014 hanya kena masalah array);
   `transcript` tetap `NOT NULL` sebagai bytea.
3. Go side: kunci sudah ada (`ENCRYPTION_KEY` di config, diinjeksi service);
   penulis berubah jadi `pgp_sym_encrypt($n, $key)`, pembaca jadi
   `pgp_sym_decrypt(col, $key)`.
4. Nomor migrasi: **020_encrypt_transcript_columns.sql** (019 terpakai dedupe).
   Idempotency: pola 014 tidak pakai IF NOT EXISTS pada ALTER TYPE (ALTER dua
   kali akan gagal karena kolom sudah bytea) — ikuti perilaku itu dan
   tuliskan di header "jangan dijalankan dua kali", atau bungkus dengan cek
   information_schema seperti guard test. Rekomendasi: cek
   `information_schema.columns.data_type = 'bytea'` di awal file dengan
   `DO $$ ... $$` supaya aman dijalankan ulang.

## 3. Urutan migrasi dan deploy (BEDA dari 019 — wajib downtime singkat)

019 bisa jalan sebelum/sesudah deploy karena hanya menambah kolom nullable.
020 **mengubah tipe kolom yang ditulis backend lama** — backend lama yang
masih berjalan setelah migrasi akan GAGAL menulis (INSERT plaintext ke kolom
bytea → error 500 di tiap voice/yellow request). Urutan wajib:

1. Stop backend (atau jalankan pada jendela sepi — sistem offline beberapa
   menit; FallGuard tetap mendeteksi offline dan SOS native berstatus NO
   CREDENTIALS/FAILED → antrean offline Dart menampung).
2. Backup dump tabel terdampak (`pg_dump -t voice_command_logs -t
   yellow_alert_logs -t emergency_alerts`) — rollback bergantung pada ini
   (lihat §5).
3. Jalankan migrasi 020 dalam SATU sesi (SET key + ALTER).
4. Deploy backend versi baru (kode decrypt/encrypt).
5. Verifikasi: `SELECT transcript FROM voice_command_logs LIMIT 1` harus
   `\x...` (bytea); lakukan satu POST /voice/process uji lalu cek barisnya
   terbaca kembali via query decrypt manual.

Tidak ada backfill konversi terbalik; plaintext lama dikonversi sekaligus oleh
ALTER USING.

## 4. Dampak ke query dan eval

- `GetActivityLog`: query yellow_alert_logs menambah `pgp_sym_decrypt(symptoms, $key)` — service sudah memegang `encryptionKey` (dipakai untuk
  medication_name) ✓ tidak ada perubahan konstruktor.
- `GetAlerts`/`emergencyAlertColumns`: menambah decrypt `symptom_reported`
  — `scanEmergencyAlert` tetap; kunci dibawa `EmergencyService` (tambah field,
  seperti GuardianActivityService).
- `TriggerYellowAlert`/`logCommand`: INSERT jadi encrypt.
- **Eval Bab 4**: `cmd/eval` membaca dataset CSV, bukan DB → **tidak
  terdampak**. Transkrip produksi di `voice_command_logs` dipakai audit manual
  — setelah migrasi, query audit wajib membungkus `pgp_sym_decrypt(transcript,
  key)`; tulis satu query contoh di komentar migrasi agar Izuku tidak menebak.
- Privacy log: tidak berubah (transkrip tidak pernah di-log ke stdout).

## 5. Risiko rollback

- `ALTER TYPE` bersifat destruktif-in-place: rollback versi kode bisa (backend
  lama bisa baca bytea? TIDAK — backend lama scan plaintext → rusak), jadi
  rollback berarti **restore dump dari langkah §3.2** + turunkan versi
  backend. Tulis runbook restore di header migrasi.
- **Kunci hilang/salah** = seluruh kolom terenkripsi tidak terbaca; kunci
  SAMA dengan 014 — satu kunci untuk semua kolom kesehatan; kehilangan kunci
  berarti kehilangan semua data terenkripsi (dokumentasi 014 sudah menyebut
  "no key rotation support" — rotasi tetap future work).
- Perubahan ukuran/performance: bytea lebih besar dari TEXT dan decrypt per
  baris menambah biaya CPU kecil pada GetActivityLog/GetAlerts (batas 100
  baris) — dianggap dapat diterima, diukur **Not measured**.

## 6. Rekomendasi

1. Eksekusi **satu** migrasi 020 menaungi ketiga kolom sekaligus (bukan tiga
   migrasi), sesudah sesi perangkat D7/NFR selesai dan sebelum Bab 4 ditulis
   — menghindari mengubah schema di tengah pengambilan data.
2. Kunci tetap `ENCRYPTION_KEY` (014) — tidak ada secret baru.
3. Tulis kebijakan retensi transkrip di naskah (mis. hapus voice_command_logs
   > 6 bulan) bersamaan dengan eksekusi 020 — S-1 + retensi menutup risko
   penuhnya.
4. Test yang disiapkan saat implementasi: DB round-trip terenkripsi untuk
   ketiga kolom (pola `medication_drug_class_test.go`), dan regresi
   GetActivityLog tetap menampilkan gejala setelah decrypt.
