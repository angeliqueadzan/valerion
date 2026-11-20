# Checklist Uji Perangkat — Sesi D7 (Valerion)

> Lembar induk sesi perangkat. Semua sel Hasil diisi **hanya setelah run
> nyata** — sebelum itu tetap tertulis **Not measured** (aturan evidence
> integrity, AGENTS.md §6). Lembar terpisah yang sudah ada dirujuk, bukan
> diduplikasi: `hasil-testing/nfr/NFR-02_latensi-fcm.md`,
> `tools/nfr02_capture.sh`, `tools/nfr03_uptime.sh`.

## Info sesi (isi sebelum mulai)

| Field | Isi |
|---|---|
| Tanggal / jam | __________________ |
| Commit aplikasi + backend (`git rev-parse HEAD` di dua repo? satu repo) | __________________ |
| Perangkat HW (model, Android, serial adb) | __________________ |
| Perangkat Guardian (model, Android, serial adb) | __________________ |
| Jaringan (Wi-Fi/seluler, operator) | __________________ |
| Backend berjalan di | __________________ |
| `FIREBASE_CREDENTIALS_PATH` terpasang (bukan dev mode)? | ya / tidak |

## 0. Battery exemption (S-9 lanjutan — verifikasi permintaan)

Tinjauan kode (sebelum sesi, tanpa perubahan): `requestIgnoreBatteryOptimizations()`
di `fall_guard_permissions.dart:83-88` memeriksa status lalu meminta izin;
tombol **BATERAI** di banner izin `home_screen.dart:306-315` memanggilnya dan
menampilkan SnackBar jujur ("ulangi via Pengaturan bila service sering mati");
manifest kini mendeklarasikan `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`
(commit 7dca384) — sebelumnya tidak ada, sehingga dialog langsung tidak
tersedia. Perilaku fallback: tombol **PENGATURAN** membuka layar Settings OEM.

| # | Langkah | Hasil yang dicatat | Hasil |
|---|---|---|---|
| 0.1 | Buka banner izin di HW → tekan **BATERAI** | Dialog sistem exemption muncul? (ya/tidak — bila tidak, OEM memblokir dialog langsung) | Not measured |
| 0.2 | Setujui dialog | `adb shell dumpsys deviceidle whitelist` memuat `id.valerion.app`? | Not measured |
| 0.3 | Tolak dialog → tekan **PENGATURAN** | Layar settings exemption terbuka dan bisa diaktifkan manual? | Not measured |
| 0.4 | Revoke exemption dari Settings | `whitelist` tidak lagi memuat paket; banner muncul lagi? | Not measured |

## 1. NFR-02 — latensi SOS FCM ≤ 5 s

Ikuti lembar khusus `hasil-testing/nfr/NFR-02_latensi-fcm.md` (prosedur
`tools/nfr02_capture.sh` + `tools/nfr02_latency.dart`, 20 percobaan, koreksi
offset jam). Prasyarat: penanda `[NFR02]` tersedia sejak commit 2026-11-16;
jalur kirim kini memakai `PositionPrefetch` (budget 1 s + fallback last-known)
untuk **ketiga** sumber SOS sejak commit 44f72bd — catat kondisi GPS tiap
percobaan sesuai bagian "Batasan" lembar itu.

| Ukuran | Hasil |
|---|---|
| p50 / p95 / max (ms) dari 20 percobaan | Not measured |
| `max ≤ 5000 ms`? | Not measured |
| Ketelitian offset jam | Not measured |

## 2. NFR-03 — Foreground Service hidup 8 jam

`tools/nfr03_uptime.sh` + `tools/nfr03_uptime.dart`. Prasyarat: battery
exemption disetujui (bagian 0), layar boleh mati, perangkat tidak di-charge
bila ingin menyatu dengan NFR-10.

| Ukuran | Hasil |
|---|---|
| Uptime service tanpa dimatikan OS (8 jam)? | Not measured |
| Jumlah restart START_STICKY yang terjadi | Not measured |
| Patch lokasi tiap ±3 menit tetap terkirim? | Not measured |

## 3. NFR-10 — konsumsi baterai ≤ 15% / 8 jam

Sampling kini **fixed 50 Hz** (keputusan D2) — verifikasi lewat logcat baris
`[FallGuard] detector=native sampling=50Hz ...` yang dicetak sekali per sesi
monitoring (`logSessionParameters`). Uji dengan Battery Historian / Android
Profiler selama run 8 jam yang sama dengan bagian 2 bila memungkinkan.

| Ukuran | Hasil |
|---|---|
| Sampling efektif di perangkat (OS memperlakukan RATE_US sebagai hint) | Not measured |
| Persentase baterai terpakai selama 8 jam | Not measured |
| `≤ 15%`? | Not measured |

## 4. Mode Senyap (FR-25)

Pertanyaan terbuka dari D24: apakah **FallAlarmService** (siren countdown,
USAGE_ALARM) masih berbunyi ketika Mode Senyap aktif — desainnya memang
demikian (SOS tidak boleh dibungkam), sedangkan pengingat obat harus senyap.

| # | Langkah | Hasil yang dicatat | Hasil |
|---|---|---|---|
| 4.1 | Aktifkan Mode Senyap → tunggu dosis due | Notifikasi pengingat tampil **tanpa suara**? | Not measured |
| 4.2 | Picu countdown jatuh saat Mode Senyap aktif | Siren + getaran tetap berbunyi? (harus YA) | Not measured |
| 4.3 | Mode Senyap aktif → Yellow Alert | Notifikasi silent channel, tanpa suara? | Not measured |
| 4.4 | Restart app saat Mode Senyap aktif | Pengingat tetap senyap setelah restart (cache S-05)? | Not measured |

## 5. FR-26 — watchdog service dimatikan OS

Batasan platform (catat di laporan, bukan bug): **Force stop** membatalkan
alarm dan memblokir receiver sampai app dibuka manual — tidak ada app yang
bisa melaporkan force-stop-nya sendiri. Gunakan penghentian yang masih
memungkinkan laporan: `adb shell am kill <package>` atau pembunuhan proses via
OEM. Dua jalur deteksi: `onDestroy` (detik) dan alarm 15-menit (batas terlama).

| # | Langkah | Hasil yang dicatat | Hasil |
|---|---|---|---|
| 5.1 | Bunuh proses HW (app dalam foreground) | Notifikasi persisten "Deteksi jatuh sedang tidak aktif" tampil? | Not measured |
| 5.2 | Periksa inbox Guardian ≤ 1 menit | Entri `monitoring_stopped` + push masuk? | Not measured |
| 5.3 | Biarkan mati > 5 menit tanpa app dibuka | Laporan TIDAK terulang (latch 5 menit / idempotensi)? | Not measured |
| 5.4 | Bunuh proses saat app di background/layar mati | Layer-1 onDestroy gagal → layer-2 alarm 15 menit menutup? | Not measured |
| 5.5 | Buka app lagi | Notifikasi hilang, inbox berhenti bertambah? | Not measured |
| 5.6 | Reboot perangkat saat monitoring "diharapkan" | Alarm watchdog re-arm pasca `BOOT_COMPLETED`? | Not measured |

## 6. Overlay SOS saat layar terkunci (FR-04 + USE_FULL_SCREEN_INTENT)

| # | Langkah | Hasil yang dicatat | Hasil |
|---|---|---|---|
| 6.1 | Layar mati + terkunci → picu deteksi jatuh (dummy, sesuai aturan keselamatan sesi) | Full-screen intent membangunkan layar dan menampilkan countdown 15 s? | Not measured |
| 6.2 | Saat terkunci | Label "SAYA BAIK-BAIK SAJA" / "KIRIM SOS SEKARANG" terbaca (28 sp)? | Not measured |
| 6.3 | Tekan BATAL di lock screen | Countdown berhenti; entri `fall_cancelled` masuk timeline Guardian? | Not measured |
| 6.4 | Biarkan countdown habis tanpa respons | SOS terkirim; FCM Guardian ≤ 5 s (nyambung ke lembar NFR-02)? | Not measured |
| 6.5 | Jalur suara: 2× TIDAK_DIKENAL / offline | `VoiceSosOverlay` layar penuh tampil dengan alasan eskalasi? | Not measured |

## Yang tidak tercakup lembar ini

- Akurasi intent (Bab 4) — instrumen `cmd/eval` + dataset v2 (belum dibangun).
- Load test NFR-07 — `tools/k6/` (belum pernah dijalankan; lihat README-nya).
- Deteksi jatuh akurasi per ketinggian — lembar sesi A
  `hasil-testing/fallguard/`.
