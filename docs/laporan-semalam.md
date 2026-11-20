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

S-1 enkripsi transkrip (butuh migrasi), dataset evaluasi v2, refactor
detektor jatuh, revisi naskah TA. Plus dua pesan commit dengan cacat kosmetik
menunggu reword manual (`b96563f`, `bc4c2c4` — juga di keputusan-pending).
S-4 dedupe SOS: **desain disetujui 2026-11-22 dan dieksekusi** — lihat
bagian berikut.

---

## Langkah 5e — dedupe SOS/Yellow (eksekusi 2026-11-22)

Desain disetujui dengan dua perubahan wajib yang keduanya diimplementasikan:
(a) **tanpa jendela waktu** — dedupe by id; (b) **Yellow Alert ikut**;
(c) nama migrasi `019_sos_client_event_id.sql`; plus dua ketentuan tambahan:
unique index memakai **(heart_warrior_id, client_event_id)** (id satu pasien
tidak pernah menelan pasien lain) dan kolom **`notified_at`** dengan aturan
rescue (duplikat + notified_at NULL → dispatch diulang; duplikat + notified_at
terisi → ditekan sepenuhnya; dua kategori log terpisah).

| Commit | Isi | Verifikasi |
|---|---|---|
| `3e1d1e5` | Migrasi 019 — **file saja, tidak dijalankan**; idempotent (IF NOT EXISTS semua) | — (file SQL) |
| `6d2e641` | Backend: `TriggerSOS` + `TriggerYellowAlert` dengan `ON CONFLICT (heart_warrior_id, client_event_id) DO NOTHING`, read-back ter-scoping pasien yang sama, rescue rule `notified_at`, `markAlertNotified` best-effort; model `client_event_id` (max=128) + flag respons `duplicate`; 5 test DB-dependent | `gofmt`/`build`/`vet` bersih; `go test ./...` ok; 5 test dedupe **SKIP** (migrasi 019 belum di-apply — mulai menegakkan setelah di-apply) |
| `8e62e60` | Dart: id dibuat sekali per alert logis (Random.secure + salt, tanpa dependency baru), dipakai ulang di retry in-provider, payload antrean offline, dan flush; Yellow Alert id per panggilan; ApiService param test seam | analyze bersih; `flutter test` **126 pass + 1 skip**; 4 test baru lulus |
| `d1df35f` | Native: `NativeSosClient.sendSos` param `clientEventId` (default UUID baru per panggilan) + `newClientEventId()`; `NativeFallCountdown.expire()` membuat **satu id sebelum loop 3 percobaan** dan memakainya di semua attempt. `NativeFallDetector.kt`, `fall_detector.dart`, `FallGuardService.kt` tidak disentuh | analyze bersih; test 126 pass + 1 skip; **APK build sukses** |

### Migrasi 019 — langkah persis untuk Izuku (agen tidak menjalankan)

1. **URUTAN WAJIB: jalankan migrasi ini SEBELUM men-deploy backend versi ini.**
   Backend baru mengirim kolom `client_event_id` pada INSERT — di atas DB
   tanpa 019, setiap SOS/Yellow ber-id akan gagal 500 (fail loudly, bukan salah
   simpan). Urutan aman: migrasi → deploy backend. Kalau backend baru sudah
   tak sengaja berjalan duluan, cukup jalankan migrasi segera; SOS yang
   tertahan di antrean offline klien akan meng-flush sendiri setelahnya.
2. Buka SQL tool ke **database yang sama** dengan yang dipakai backend
   (`DATABASE_URL` di `backend/.env`).
3. Jalankan isi `backend/migrations/019_sos_client_event_id.sql` apa adanya —
   tiga statement, semuanya idempotent (aman diulang):
   `ADD COLUMN IF NOT EXISTS client_event_id TEXT`,
   `ADD COLUMN IF NOT EXISTS notified_at TIMESTAMPTZ`,
   `CREATE UNIQUE INDEX IF NOT EXISTS ux_emergency_alerts_patient_client_event
   ON emergency_alerts (heart_warrior_id, client_event_id) WHERE client_event_id IS NOT NULL`.
4. Verifikasi:
   ```sql
   SELECT column_name FROM information_schema.columns
    WHERE table_name = 'emergency_alerts'
      AND column_name IN ('client_event_id', 'notified_at');          -- 2 baris
   SELECT indexname FROM pg_indexes
    WHERE indexname = 'ux_emergency_alerts_patient_client_event';    -- 1 baris
   ```
5. Deploy backend versi ini, lalu tegakkan test dedupe:
   `go test ./internal/service/ -run "Dedupe|SameId" -v` — lima test yang
   semalam SKIP kini wajib lulus.
6. Tidak perlu backfill; tidak ada perubahan pada baris lama (NULL = di luar
   dedupe). Perilaku klien lama tidak berubah.

### Tambahan pada daftar "tidak bisa diverifikasi tanpa perangkat"

- Perilaku dedupe/rescue nyata di perangkat (retry dengan jaringan
  terputus-nyambung, flush antrean lintas restart) — **Not measured**; test
  dedupe backend baru menegakkan setelah 019 di-apply.

---

## Sesi lanjutan 2026-11-22 (8 langkah, satu commit per item)

Hash awal sesi: `887ab44`. Total commit sesi ini: **8** (7 implementasi + 1
dokumen; self-review item 8 adalah laporan, bukan commit).

| Langkah | Commit | Isi | Verifikasi |
|---|---|---|---|
| 1 | `bf40295` | FR-16: counter TIDAK_DIKENAL pindah ke `VoiceSessionProvider` (di luar State sheet) — lintas sesi sheet; reset saat intent dikenal / saat eskalasi SOS; backend masih menerima `consecutive_unknown` | analyze bersih; test **130 pass + 1 skip**; 4 test provider baru (lintas sesi, reset dikenal, reset SOS, tanpa notify palsu). Wiring sheet-level diuji di tinggal provider + analyze (STT harness tidak ada) |
| 2 | `13de026` | Badge unread di bottom nav (`GuardianNavBar` publik, pill >9 jadi 9+) + `GuardianNotificationProvider` single source of truth + refresh tab inbox/aktivitas saat dipilih (GlobalKey.refresh) | analyze bersih; test **138 pass + 1 skip**; 4 test nav (badge 0/3/9+/tap) + 4 test provider (parse feed, markRead, markAllRead, error) |
| 3 | `380373d` | Tie-breaker deterministik lini masa: timestamp desc → type asc → id asc; `ActivityItem.ID` dari row id (medikasi: schedule id); `sort.SliceStable` | build/vet ok; `go test ./...` ok; 2 test DB baru **PASS** (tie id asc lintas 2 panggilan; sos sebelum yellow_alert pada timestamp sama) |
| 4 | `8c1b0a4` | CORS: `*` → allowlist `CORS_ALLOWED_ORIGINS`; kosong = fallback dev loopback (localhost/127.0.0.1/::1/10.0.2.2, port bebas); preflight 204 dengan/tanpa ACAO; `Vary: Origin` | build/vet ok; 5 test CORS baru PASS; **klien native tak terpengaruh** (tak pernah kirim Origin; middleware tidak pernah memblokir request) |
| 5 | `0f64cd8` | Baseline: fuzzy multi-kata per kata (greedy in-order, filler dilewati); sebelumnya multi-kata tak pernah bisa match fuzzy. Prompt v1 + SHA-256 pin **tidak disentuh**; keputusan-pending §3b: baseline lama wajib re-run | build/vet ok; test baseline **7 test PASS**. 4 iterasi fixture — semua kegagalan adalah fixture bertabrakan dengan perilaku satu-kata pra-eksisting (`saya`≈`dada`, `enak`≈`sesak`, `anak`≈`apa`) atau ekspektasi prioritas yang salah; bukan defect kode |
| 6 | `941dbba` | Dokumentasi "Bulan" = rolling 30 hari (bukan bulan kalender) di `GetReport`, `ClinicalReportScreen`, dan revisi-naskah-ta.md §D — perilaku tidak berubah | build/vet ok; analyze bersih; test service ok |
| 7 | `d52ee7a` | Desain S-1 (`docs/desain-s1-enkripsi-transkrip.md`): 3 kolom terdampak, pola 014, **urutan wajib downtime** (beda dari 019), dampak query/eval (cmd/eval tak terdampak — baca CSV), risiko rollback (ALTER destruktif, kunci tunggal), rekomendasi | dokumen; tidak ada kode/migrasi |
| 8 | — (laporan) | Self-review `git diff 887ab44..HEAD` | Temuan di bawah |

### Temuan self-review (dilaporkan apa adanya, tidak diperbaiki diam-diam)

1. **Dua GET pada tiap pilih tab Notifikasi** (item 2): `_selectTab` memanggil
   `_inboxKey.currentState?.refresh()` yang sudah memanggil
   `provider.load()` **dan** `provider.load()` lagi di `_selectTab`. Fix
   kandidat satu baris (buang salah satu). Keputusan sengaja tidak dieksekusi
   di luar instruksi — tandai untuk item perbaikan berikutnya.
2. **Duplikasi load saat dashboard dibuka**: initState dashboard dan initState
   NotificationScreen sama-sama memanggil `provider.load()` (dua GET saat
   pertama render). Idempotent dan kecil; kandidat: guard `loading`.
3. **Perubahan kontrak halus (disengaja, item 1)**: POST /voice/process kini
   mengirim hitungan lintas sesi — backend `ShowSOS` bisa true pada sesi
   pertama setelah sesi sebelumnya meninggalkan counter 1. Selaras dengan
   FR-16, tapi berarti respons backend berubah dibanding perilaku lama.
4. **`catch (_) {}` pada PATCH mark-read** dipertahankan dari kode lama
   (audit M-3 sudah mendokumentasikannya); kini berada di provider dengan
   komentar, bukan hilang.
5. Tidak ada test yang dilemahkan, tidak ada error baru yang ditelan diam-diam
   (semua `catch` baru membawa log atau komentar semantik), tidak ada file di
   luar lingkup tiap item, dan ketiga file detektor yang dilarang **tidak
   tersentuh** (terverifikasi dari daftar file diff).

### Butuh perangkat (Not measured)

Perilaku badge/refresh nyata di perangkat; eskalasi FR-16 lintas sesi pada
STT asli; konsumsi CPU/ukuran setelah enkripsi S-1 (masih desain); load test
k6 masih belum pernah dijalankan.

### Butuh keputusan Izuku

- Fix satu baris temuan #1 (double GET) — atau biarkan.
- Penomoran migrasi S-1: rekomendasi 020 (lihat dokumen desain).
- Re-run baseline Bab 4 setelah item 5 (keputusan-pending §3b).
