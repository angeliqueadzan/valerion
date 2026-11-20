# Laporan Sesi Semalam (2026-11-21 → 2026-11-22)

Eksekusi instruksi 8 langkah, satu commit per item. **Tidak ada push, tidak ada
`git clean`/`reset --hard`/`--amend`**; staging selalu `git add <path eksplisit>`
dengan cek `git diff --cached --stat` + grep sekretaris sebelum tiap commit.
Total commit `cafcf80..HEAD` saat laporan ini ditulis: **31**.

## Item per item

### 1. Hitungan commit + track revisi-naskah — sudah selesai malam sebelumnya
- Hitungan dilaporkan salah dini hari ("18"), dikoreksi: **19** commit pada saat
  itu (sekarang 31).
- `docs/revisi-naskah-ta.md` ter-track via negasi `.gitignore` — commit
  **`4fb6388`**. Tidak ada kerja baru malam ini; diverifikasi `git ls-files`.

### 2. NFR-04 (28 sp / 120 dp) — sudah selesai malam sebelumnya
- Commit **`abe1e31`** (fall_countdown_overlay 22/20→28 sp; sos_widget_info
  80→120 dp; layout label 20→28 sp; `nfr04_tap_target_test` +2 guard).
- Verifikasi saat itu: `flutter analyze` bersih; `flutter test` 119 pass +
  1 skip; `flutter build apk --debug` sukses (validasi XML; warning SDK-XML v4
  pra-eksisting, tidak fatal).

### 3. S-12 queue pending-SOS saat logout — sudah selesai malam sebelumnya
- Commit **`edb4eb7`** (bindEmergencyCleanup + clearPendingSos remove-key +
  3 test).
- Verifikasi saat itu: analyze bersih; **122 pass + 1 skip**.

### 4. S-2 log error dispatch — sudah selesai malam sebelumnya
- Commit **`3e9744c`** (interface `alertDispatcher` di consumer + helper
  `notifyGuardiansBestEffort`; 4 call-site: SOS, Yellow, monitoring-stopped,
  BANTUAN; fail-open dipertahankan; test pure `alert_dispatch_test.go`).
- Verifikasi saat itu: `gofmt`/`go build`/`go vet` bersih; `go test ./...` ok.

### 5. S-3 goroutine pairing — refactor sudah ada (`bc4c2c4`), **test baru malam ini**
- Commit **`aa9916e`**: 2 test integrasi berbasis channel-dispatcher membuktikan
  goroutine notifikasi berjalan pada context **dengan deadline 0–10 s**.
- Verifikasi malam ini: `gofmt`/`build`/`vet` bersih; `go test ./...` ok.
- **Status test: SKIP di DB dev** — migrasi `015_pairing_code_expiry.sql` belum
  di-apply (kolom `pairing_code_expires_at` tidak ada; ditemukan saat run
  pertama gagal, percobaan ke-2 memakai guard skema ala
  `TestTriggerSOS_NullLocation`). Mulai menegakkan setelah Izuku apply 015.
- **Temuan penting:** `testPool` memuat `backend/.env`, jadi **test DB-dependent
  benar-benar berjalan di mesin ini** — pernyataan sebelumnya bahwa mereka
  "skip di mesin ini" keliru dan dikoreksi.

### 6. Harness k6 (S-5) — baru
- Commit **`84a80a9`**: `valerion_app/tools/k6/critical_load.js` (100 VU/60 s;
  `BASE_URL` wajib tanpa default; Mode A read-only, Mode B `is_test=true`
  tanpa FCM; `summaryTrendStats` p50/p95/p99; `handleSummary` mencetak satu
  baris `NFR-07 RESULT`) + `README.md` (prosedur, cara mencatat persentil &
  error rate, kriteria BT-10 sebagai *rencana*).
- **Tidak dijalankan** sesuai aturan; tidak ada sisi Dart/Go yang berubah
  sehingga analyze/test/build tidak berlaku untuk item ini.

### 7a. Satu sumber threshold baterai — baru
- Commit **`1b70dd5`**: konstanta diekspor `service.LowBatteryThreshold`;
  handler PATCH lokasi kini memakai konstanta itu (bukan `15` hardcoded).
  Perilaku tidak berubah.
- Verifikasi: `gofmt` bersih; `go build`/`go vet` OK; `go test ./...` ok.

### 7b. Hapus kode mati `patient_name` — baru
- Commit **`c1e3ab7`**: field/getter/setter `patientName` dihapus (zero
  callers); payload SOS, antrean offline, dan flush tidak lagi membawa field
  itu; identitas tetap dari JWT, nama tampilan dari profil HW di server.
  Populasi dari profil **tidak** dipilih karena butuh wiring profil HW saat
  login (tidak trivial) — sesuai ketentuan item.
- Verifikasi: `flutter analyze` bersih; `flutter test` **122 pass + 1 skip**.

### 7c. Pin HS256 di ParseToken — baru
- Commit **`7c22592`**: keyfunc kini membandingkan tepat
  `jwt.SigningMethodHS256` (sebelumnya seluruh keluarga HMAC — audit M-1);
  `TestParseToken_PinsHS256` (pure unit): HS256 diterima, HS384/HS512 ditolak
  dengan secret sama, `alg=none` ditolak.
- Verifikasi: `gofmt` bersih; `go build`/`go vet` OK; `go test ./...` ok.
- Catatan proses: penulisan test butuh **tiga perbaikan kompilat kecil**
  (argumen berlebih, variabel tak terpakai, `Alg` method vs field) — semuanya
  error mekanis di file test baru, terselesaikan satu per satu; tidak ada
  `git restore` yang diperlukan.

### 8. S-9 lanjutan — review read-only + checklist baru
- Commit **`e099fe6`**: tinjauan `requestIgnoreBatteryOptimizations`
  (`fall_guard_permissions.dart:83-88`) + tombol BATERAI/PENGATURAN
  (`home_screen.dart:306-315`) + manifest (7dca384) — **tanpa perubahan kode**;
  `docs/checklist-uji-perangkat.md` (bagian 0 battery exemption, NFR-02/03/10,
  Mode Senyap, watchdog FR-26, overlay SOS layar terkunci; semua sel hasil
  "Not measured"). Tidak ada sisi kode yang berubah pada item ini.

## Verifikasi kumulatif terakhir (apa adanya)

- Flutter: `flutter analyze` bersih; `flutter test` **122 pass + 1 skip**
  (skip = parity rekaman K-06, pra-eksisting) — terakhir dijalankan penuh pada
  item 7b; item 7c/8 tidak menyentuh sisi Dart.
- Go: `gofmt` bersih; `go build ./...`, `go vet ./...`, `go test ./...` ok —
  terakhir dijalankan penuh pada item 7c.
- APK build: sukses pada item 2 (`flutter build apk --debug`).

## Tidak bisa diverifikasi tanpa perangkat

- Dialog battery exemption + `dumpsys deviceidle whitelist` (S-9).
- Angka NFR-02 (≤5 s), NFR-03 (uptime 8 jam), NFR-10 (≤15%/8 jam).
- Matriks Mode Senyap di perangkat (termasuk FallAlarmService vs Silent Mode,
  pertanyaan terbuka D24).
- Perilaku watchdog FR-26 saat proses dibunuh OS (dua layer, latch, reboot).
- Overlay SOS saat layar mati/terkunci + `VoiceSosOverlay` di lock screen.
- Latensi/konkurensi k6 (harness belum pernah dijalankan).
- Perilaku STT on-device dan pengiriman FCM end-to-end.

## Sengaja tidak dikerjakan (keputusan Izuku)

S-4 dedupe SOS (desain menunggu persetujuan — lihat
`docs/keputusan-pending.md`), S-1 enkripsi transkrip (butuh migrasi),
dataset evaluasi v2, refactor detektor jatuh, revisi naskah TA. Plus dua
pesan commit dengan cacat kosmetik menunggu reword manual
(`b96563f`, `bc4c2c4` — juga di keputusan-pending).
