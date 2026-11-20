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
- **Status:** desain lengkap ada di percakapan 2026-11-21; menunggu
  persetujuan sebelum migrasi ditulis (aturan: migrasi butuh keputusan Izuku).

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

## 4. Enkripsi kolom transkrip (S-1) — butuh migrasi

- **Pilihan:** enkripsi `voice_command_logs.transcript` +
  `yellow_alert_logs.symptoms` mengikuti pola migrasi 014, atau kebijakan
  retensi/penghapusan yang ditulis di naskah.
- **Rekomendasi:** keduanya — enkripsi at-rest sekarang (satu migrasi),
  retensi ditulis di Bab 3/4.
- **Status:** sengaja tidak dikerjakan malam ini (aturan Izuku: butuh migrasi).
