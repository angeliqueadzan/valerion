# Keputusan Pending (menunggu Izuku)

> Item yang butuh keputusan desain dan sengaja tidak dieksekusi. Format:
> item, pilihan, rekomendasi.

## 1. Dedupe SOS server-side (S-4 / langkah 5e, 2026-11-21)

- **Pilihan:**
  (a) dedupe by `client_event_id` (kolom TEXT nullable + partial unique index
  `WHERE client_event_id IS NOT NULL`, `ON CONFLICT DO NOTHING`, tanpa jendela
  waktu — id unik per alert logis) — *rekomendasi*;
  (b) varian ber-jendela waktu per HW — **ditolak oleh analisis** karena bisa
  menelan SOS kedua yang genuin di dalam jendela; hanya layak sebagai log
  peringatan observability (duplikat datang > 1 jam setelah baris pertama);
  (c) tidak mengerjakan (status quo: retry bisa double-alert).
- **Rekomendasi:** (a), plus Yellow Alert ikut (satu kolom `emergency_alerts`
  menaunggi keduanya); nama migrasi `019_sos_client_event_id.sql` (tidak
  bentrok dengan `019_device_tokens.sql` opsi C yang tidak pernah ditulis).
- **Status: DISETUJUI 2026-11-22 dengan dua perubahan wajib** — unique index
  memakai (heart_warrior_id, client_event_id) dan kolom `notified_at` dengan
  aturan rescue (duplikat NULL → re-dispatch; duplikat terisi → suppress).
  **Diimplementasikan:** migrasi `3e1d1e5` (file, BELUM dijalankan),
  backend `6d2e641`, Dart `8e62e60`, native `d1df35f`.
  **Sisa aksi Izuku:** jalankan migrasi 019 SEBELUM deploy backend baru
  (langkah persis di `docs/laporan-semalam.md` §Migrasi 019), lalu jalankan
  `go test ./internal/service/ -run "Dedupe|SameId" -v` untuk menegakkan.

## 2. Migrasi 015 belum di-apply di DB dev

- **Temuan:** test integrasi pairing baru (aa9916e) skip karena kolom
  `pairing_code_expires_at` tidak ada di DB dev; 014/016/017/018 tampaknya
  sudah ter-apply (suite lain hijau), jadi 015 terlewat.
- **Aksi (milik Izuku, bukan agen):** jalankan `015_pairing_code_expiry.sql`
  sesuai runbook di file migrasi. Dampak kalau tidak: test S-3 tetap skip dan
  kode pairing bertahan di jalur "tanpa expiry" untuk DB itu.

## 3. Dua pesan commit rusak (kosmetik, butuh rebase manual)

- `b96563f` — pesan menyebut fitur D3/D4 lengkap; delta aktual hanya 2 baris
  (pass `hw_id` envelope; fitur sudah ada di `cafcf80`).
- `bc4c2c4` — satu kalimat body kehilangan kode dalam backtick karena
  substitusi shell ("ran as : no timeout").
- **Rekomendasi:** `git rebase -i cafcf80` → `reword` keduanya (aman sebelum
  push; repo belum di-push).

## 3b. Baseline keyword perlu dijalankan ulang setelah fix fuzzy (item 5)

- **Perubahan (2026-11-22):** fase fuzzy `Classify` baseline kini match
  keyword multi-kata per kata (greedy in-order) — sebelumnya multi-kata tidak
  pernah bisa match fuzzy sehingga baseline lemah secara artifisial. Prompt
  Vale v1 dan SHA-256 yang ter-pin **tidak disentuh**.
- **Konsekuensi:** angka baseline lama (jika sudah dicatat di laporan
  apa pun, termasuk run 2026-10-29) **tidak lagi mewakili baseline ini** —
  jalankan ulang `cmd/eval` baseline pada dataset final sebelum menulis
  perbandingan LLM vs baseline di Bab 4.
- **Rekomendasi:** jadikan "re-run baseline" bagian tetap dari prosedur run
  Bab 4 (dieksekusi bersamaan dengan dataset v2 yang juga belum dibangun).

## 4. Enkripsi kolom transkrip (S-1) — butuh migrasi

- **Pilihan:** enkripsi `voice_command_logs.transcript` +
  `yellow_alert_logs.symptoms` mengikuti pola migrasi 014, atau kebijakan
  retensi/penghapusan yang ditulis di naskah.
- **Rekomendasi:** keduanya — enkripsi at-rest sekarang (satu migrasi),
  retensi ditulis di Bab 3/4.
- **Status:** sengaja tidak dikerjakan malam ini (aturan Izuku: butuh migrasi).
