# Usulan Revisi Naskah TA — `Implementasi Deteksi Jatuh Berbasis Sensor Inersial.docx`

> Disusun dari audit scope/SRS 2026-11-21. **Disetujui dengan koreksi** (2026-11-21):
> koreksi K1–K4 pada bagian B dan keputusan C1–C5 tercatat inline. Dokumen Word
> **belum diedit** — file ini adalah rencana eksekusi. Jalankan poin demi poin,
> lalu grep ulang nomor FR lama untuk memastikan tidak ada referensi yang tertinggal.
>
> Catatan repo: folder `docs/` ada di `.gitignore`, jadi file ini lokal saja.

## A. Penomoran ulang Tabel 3.2: 18 FR → 26 FR (skema proposal)

Pemetaan baris lama → baru. Teks baru diambil verbatim dari Proposal Tabel 3.2
kecuali yang ditandai "gabung/revisi".

| Baris lama | Isi | Aksi | Baris baru |
|---|---|---|---|
| FR-01 | FGS baca accel kontinu | keep, selaraskan redaksi proposal | FR-01 |
| FR-02 | M ≥ 2,5 G | keep, rujuk Persamaan (2.1) | FR-02 |
| FR-03 | diam (M<0,3G) — **salah fisika** | revisi rumus (B.1) | FR-03 |
| FR-04 | countdown 15 s + suara/haptic + BATAL | gabung + teks proposal | FR-04 |
| FR-05 | Red Alert FCM | renumber | FR-06 |
| FR-06 | atribut jadwal obat | renumber | FR-09 |
| FR-07 | pengingat obat | renumber | FR-10 |
| FR-08 | kepatuhan + instruksi kondisional | renumber | FR-11 |
| FR-09 | STT | renumber | FR-13 |
| FR-10 | LLM + konteks usia/diagnosis | renumber + revisi D12 (B.2) | FR-14 |
| FR-11 | TIDAK_DIKENAL ≥2 → SOS | renumber + tambah klausa offline | FR-16 |
| FR-12 | Morning Check-in | HAPUS (B.4) | — |
| FR-13 | Dashboard Guardian | renumber + gabung panel pertolongan | FR-21 |
| FR-14 | Monitor Keaktifan | renumber | FR-26 |
| FR-15 | Laporan Klinis | renumber + hapus klaim ekspor (B.5) | FR-12 |
| FR-16 | Mode Senyap | renumber, persempit ke redaksi proposal | FR-25 |
| FR-17 | SOS Widget | **gabung ke FR-06** — keputusan C1(a): tambahkan satu kalimat di FR-06: "…serta menyediakan widget layar utama dan aksi pada notifikasi persisten sehingga SOS dapat dipicu dalam satu ketukan tanpa membuka kunci perangkat." Total tetap 26 FR. | — |
| FR-18 | Yellow Alert | renumber | FR-07 |
| (tidak ada) | fall_cancellations → lini masa | TAMBAH dari proposal | FR-05 |
| (tidak ada) | kotak masuk notifikasi | TAMBAH | FR-08 |
| (tidak ada) | intent router deterministik + templat statis | TAMBAH | FR-15 |
| (tidak ada) | log perintah suara | TAMBAH | FR-17 |
| (tidak ada) | pairing kode sekali-pakai | TAMBAH | FR-18 |
| (tidak ada) | OTP Firebase → JWT | TAMBAH | FR-19 |
| (tidak ada) | formulir profil medis oleh Guardian | TAMBAH | FR-20 |
| (tidak ada) | lini masa aktivitas | TAMBAH | FR-22 |
| (tidak ada) | pembaruan posisi terakhir | TAMBAH | FR-23 |
| (tidak ada) | lokasi rujukan di peta, tanpa geofencing | TAMBAH | FR-24 |

Paragraf pembuka Tabel 3.2 (kalimat "Delapan belas kebutuhan fungsional…") → ganti
dengan redaksi proposal: "**Dua puluh enam** kebutuhan fungsional—terdiri dari
kebutuhan inti keselamatan, manajemen pengobatan, pemrosesan bahasa alami,
arsitektur multi-peran, serta pengelolaan data lokasi—tersaji pada Tabel 3.2."

## B. Revisi teks spesifik

### B.1 FR-03 (rumus diam — salah fisika) — termasuk keputusan K4

| | Isi |
|---|---|
| Lokasi | Tabel 3.2, baris FR-03 (FallGuard) |
| Lama | "Jika impak terdeteksi dan perangkat diam (**M<0,3G**) selama 10 detik, sistem mengklasifikasikan kejadian sebagai kemungkinan jatuh." |
| Baru | "Jika impak terdeteksi dan perangkat diam (**\|M − 1 G\| < 0,3 G**) selama 10 detik berturut-turut, sistem mengklasifikasikan kejadian sebagai kemungkinan jatuh." |
| Tambahan wajib (K4) | Sebutkan di Bab 3 (subbab algoritma FallGuard) bahwa implementasi menambahkan **dua variabel eksperimen** di luar spesifikasi minimal: **gerbang gyroscope ≥ 1,5 rad/s pada momen impak** (membatasi false positive "disetel keras tanpa rotasi") dan **settle grace 800 ms pasca-impak** (menyerap bouncing). Keduanya dikunci sebagai konstanta eksperimen, dicatat di log parameter sesi (`[FallGuard] detector=… sampling=50Hz …`), dan harus diungkap di Bab 4 sebagai bagian konfigurasi yang dievaluasi. |

### B.2 FR-10 → FR-14 (selaras keputusan D12: tanpa konteks pasien)

| | Isi |
|---|---|
| Lokasi 1 | Tabel 3.2, baris FR-10 |
| Lama | "…System prompt dikonstruksi dengan menyertakan dua atribut non-identifikasi langsung—usia dan diagnosis utama pasien—sebagai konteks, tanpa menyertakan nama, komorbiditas, maupun daftar obat…" |
| Baru | "…System prompt dikirim **verbatim tanpa konteks data pasien**; teks transkrip adalah satu-satunya masukan model. Prompt memuat aturan prioritas yang mengarahkan kondisi ambigu antara GEJALA dan DARURAT ke kelas DARURAT. Keputusan ini menjaga byte-identity antara prompt yang dievaluasi di Bab 4 dan prompt yang dijalankan produksi." |
| Lokasi 2 | Paragraf UU PDP (kalimat "Pengiriman ringkasan profil medis pasien ke API LLM komersial… Pasal 16 UU 27/2022… DPA…") |
| Baru (K1) | "Data profil pasien **tidak dikirim** ke API LLM pihak ketiga: system prompt tidak memuat usia, diagnosis, maupun atribut pasien lainnya. **Transkrip suara tetap keluar ke pihak ketiga** dan diakui sebagai **risiko sisa**: transkrip dapat memuat keluhan kesehatan. Mitigasi yang direncanakan: enkripsi kolom transkrip pada penyimpanan (mengikuti pola migrasi 014) dan **kebijakan retensi/penghapusan** data transkrip setelah evaluasi. Karena tidak ada data profil yang keluar, kewajiban verifikasi Data Processing Agreement (DPA) untuk atribut profil tidak berlaku; DPA penyedia tetap direview untuk penanganan transkrip sebagai bagian dari kepatuhan UU PDP. Alternatif deployment LLM open-source (Gemma 2B / Llama 3.1 8B) pada server sendiri tetap dicatat sebagai opsi future work." |
| Lokasi 3 | Paragraf batasan: "System prompt FR-10 hanya memuat umur dan diagnosis utama; komorbiditas serta obat aktif tidak disertakan." |
| Baru | "System prompt tidak memuat atribut pasien apa pun (keputusan D12, 2026-11-12); satu-satunya masukan model adalah transkrip STT." |
| Lokasi 4 | Semua referensi prosa "FR-10" yang terkait prompt → "FR-14". |

### B.3 NFR-10 (adaptive sampling → budget baterai)

| | Isi |
|---|---|
| Lokasi | Tabel 3.3, baris NFR-10 |
| Lama | "Adaptive sampling: 50 Hz saat bergerak, 10 Hz saat diam, 5 Hz malam hari (22.00–06.00) untuk menghemat baterai." / Metrik: "Battery Historian Android Profiler: 4 jam uji baterai." |
| Baru | Spesifikasi: "Foreground Service pemantauan jatuh mengonsumsi tidak lebih dari **15% kapasitas baterai selama 8 jam** pemantauan berkelanjutan pada perangkat uji, dengan laju sampling **tetap 50 Hz** sepanjang waktu (keputusan D2 2026-11-15: puncak impak berlangsung puluhan milidetik, sehingga sampling adaptif menjadikan sensitivitas fungsi dari jam — confound untuk Bab 4)." / Metrik: "Battery Historian / Android Profiler: uji baterai **8 jam**." |

### B.4 Morning Check-in (hapus total) — termasuk keputusan K2 & K3

| | Isi |
|---|---|
| Lokasi 1 | Tabel 3.2 baris FR-12 (Morning Check-in) — hapus baris. |
| Lokasi 2 | Tabel 3.6 (BT) baris BT-10 "Morning Check-in Tidak Respons" — ganti dengan BT-10 load test (K2): langkah "Jalankan k6: 100 permintaan REST konkuren ke endpoint kritis selama 60 detik". Kolom output/kriteria ditulis sebagai **rencana, bukan fakta**: "Direncanakan: nol connection error; latensi rata-rata < 500 ms. **Status: direncanakan — harness k6 belum tersedia di repositori**; skenario dieksekusi setelah harness dibuat, sebelum Bab 4 ditulis." Baris BT-11 (Yellow Alert) dipertahankan, referensi FR-nya menjadi FR-07. |
| Lokasi 3 | Paragraf kriteria (K3) — ganti kalimat kriteria dengan prioritas dan ambang eksplisit per skenario: "Kriteria keberhasilan: **BT-01 s.d. BT-09** (registrasi & login OTP, deteksi jatuh true positive, false positive HP jatuh dari meja, pembatalan SOS manual, intent DARURAT, intent GEJALA, fallback STT gagal, pengingat obat tepat waktu, pencatatan kepatuhan) berprioritas **Wajib (Must Have)** dan harus lulus **100%** — setiap skenario wajib lulus. **BT-10** (load test 100 permintaan REST konkuren) **direncanakan** dengan target nol connection error dan latensi rata-rata < 500 ms selama 60 detik; **harness k6 belum tersedia**, sehingga hasil belum dapat diverifikasi dan tidak dianggap lulus sampai dieksekusi. **BT-11** (Yellow Alert) berprioritas **Penting (Should Have)** dan harus lulus **minimal 80%**. Tabel 3.6 menyajikan 11 skenario pengujian." |

### B.5 Klaim fitur yang tidak ada di kode (evidence integrity)

| | Isi |
|---|---|
| Lokasi 1 | Baris FR-15 (Laporan Klinis): hapus kalimat "**Laporan dapat dibagikan atau diekspor** untuk ditunjukkan kepada dokter saat kunjungan kontrol rutin." — tidak ada fitur ekspor/share di kode; Proposal FR-12 juga tidak menjanjikannya. |
| Lokasi 2 | Paragraf mitigasi limitasi posisi saku: **hapus** kalimat "Sebagai mitigasi parsial, penelitian ini mengimplementasikan modul edukasi dalam onboarding aplikasi yang menjelaskan posisi optimal perangkat, disertai klip animasi pendek yang dapat diakses sewaktu-waktu." (keputusan: dihapus, bukan diimplementasikan). Paragraf berlanjut ke kalimat future work posisi alternatif. Onboarding saat ini hanya berisi alur izin + 3 poin statis. |
| Lokasi 3 | Kalimat "Widget FR-17 bergantung pada dukungan launcher…" → ubah "FR-17" menjadi "FR-06" (mengikuti C1). |

## C. Keputusan tambahan (disetujui 2026-11-21)

1. **C1 = (a):** SOS Widget digabung ke FR-06 dengan satu kalimat tambahan; total tetap 26 FR. Tidak ada FR-27.
2. **C2:** NFR-11 memakai redaksi proposal — "Kegagalan pengiriman FCM per perangkat tidak boleh menggagalkan pengiriman ke perangkat lain; setiap kegagalan dicatat pada log aplikasi untuk audit pasca-insiden" (metrik: uji simulasi token tidak valid). Teks TA lama (retry 3× eksponensial + tabel `sos_delivery_log`) tidak diimplementasikan dan dibuang.
3. **C3:** penyelarasan tabel demo D-01..D-06 vs 7 skenario proposal — **ditunda sampai Bab 4 ditulis**.
4. **C4:** NFR-05 pertahankan teks TA ("terenkripsi AES-256 via pgcrypto") karena kode mengimplementasikannya (migrasi 014/018). Dokumen proposal tidak diedit.
5. **C5:** jumlah frase uji (TA sudah 100/kelas-20) — tidak ada aksi.

## Checklist eksekusi (untuk nanti)

- [ ] A: renumber 26 baris + paragraf pembuka
- [ ] B.1 rumus FR-03 + paragraf variabel eksperimen (K4)
- [ ] B.2 empat lokasi D12 (K1 untuk paragraf UU PDP)
- [ ] B.3 NFR-10
- [ ] B.4 empat lokasi Morning Check-in (K2 untuk baris BT-10, K3 untuk paragraf kriteria)
- [ ] B.5 tiga lokasi evidence integrity
- [ ] C1 kalimat widget di FR-06; C2 NFR-11; referensi "FR-17"→"FR-06" di batasan
- [ ] Grep akhir: tidak ada lagi "Morning Check-in", "FR-19" lama (pairing TA), "FR-17" lama (widget), rumus "M<0,3G", atau "dibagikan atau diekspor"

## D. Dokumentasi periode Laporan Klinis (tambahan 2026-11-22, item 6)

Lokasi: Bab 3, paragraf FR-12 / Laporan Klinis (dan kalimat filter
"mingguan atau bulanan" bila ada di Bab 4 saat menulis hasil).

Teks yang perlu ditambahkan/dipertegas di naskah: filter "Bulan" pada Laporan
Klinis adalah **jendela bergulir 30 hari terakhir** (rolling 30 days, berakhir
hari ini), **bukan bulan kalender**. Filter "Minggu" = 7 hari terakhir
(bergulir). Alasan desain: laporan menjawab "kondisi kepatuhan 30 hari
terakhir" yang dibutuhkan dokter saat kunjungan kontrol, tanpa menambah
logika batas bulan kalender; grid menampilkan tanggal aktual sehingga
pembaca tetap melihat rentang persisnya.

Implikasi penulisan di Bab 4: jangan menulis "per bulan" atau "per bulan
kalender" untuk filter ini; tulis "per 30 hari terakhir (rolling)". Dicatat
pula di kode: `medication_service.go::GetReport` dan
`clinical_report_screen.dart` (komentar PERIOD SEMANTICS).
