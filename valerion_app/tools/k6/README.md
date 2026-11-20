# Harness k6 — NFR-07 / BT-10

Harness load test minimal: **100 VU selama 60 detik** ke endpoint kritis backend.
`critical_load.js` belum pernah dijalankan — seluruh angka dalam laporan harus
berasal dari run nyata yang dicatat di `docs/hasil-testing/`, bukan dari membaca
skrip ini.

## Keselamatan (WAJIB dibaca dulu)

1. `BASE_URL` **wajib** diisi dan **tidak punya default** — skrip gagal cepat
   bila kosong. Arahkan HANYA ke backend sekali-pakai (DB test, container
   sendiri). Jangan pernah ke deployment berisi data pasien nyata.
2. **Mode A (default)** — read-only `GET /api/v1/pairing/status` (auth-gated).
   Aman untuk backend apa pun yang punya akun test.
3. **Mode B (`K6_IS_TEST=true`)** — `POST /emergency/sos` dengan `is_test=true`.
   Backend menulis ke `fall_events_test` dan **sengaja tidak mengirim FCM**,
   jadi tidak ada Guardian yang terbangun — tetapi akun di JWT **harus** ada di
   `TEST_SOS_USER_IDS` backend (bila tidak, semua request balik 403 dan itu
   temuan, bukan angka), dan run tetap menulis baris ke DB target.

## Prosedur menjalankan

```bash
# 1. Backend sekali-pakai berjalan (DB test), lalu:
export BASE_URL="http://127.0.0.1:8080"
export K6_TOKEN="<JWT sesi test account dari POST /api/v1/auth/register>"
# Mode B (opsional):
export K6_IS_TEST="true"
export K6_SUMMARY_FILE="nfr07-summary.json"

# 2. Jalankan k6 dari folder ini:
k6 run critical_load.js
```

Catatan: k6 (grafana/k6) harus terpasang terpisah — tidak ada di
dependencies proyek dan tidak di-commit di sini.

## Cara mencatat p50/p95/p99 dan error rate

1. `handleSummary` mencetak satu baris `NFR-07 RESULT {...}` ke stdout berisi
   `p50_ms`, `p95_ms`, `p99_ms`, `avg_ms`, `max_ms`, `error_rate`,
   `http_reqs_total` — salin baris itu apa adanya ke lembar hasil, jangan
   diketik ulang dari ingatan.
2. JSON lengkap tersimpan sesuai `K6_SUMMARY_FILE` (default `summary.json`)
   — lampirkan file ini sebagai bukti mentah bersama lembar hasil.
3. `error_rate` = proporsi request gagal (`http_req_failed.rate`); 0.02 = 2%.
4. Untuk analisis lanjutan: `jq '.metrics.http_req_duration.values' nfr07-summary.json`.
5. Batasan yang wajib ditulis bersama hasil: `t1` handler FCM dan durasi di
   sini adalah sisi backend saja — NFR-02 (≤5 s end-to-end) diukur alat lain
   (`tools/nfr02_capture.sh`); angka NFR-07 tidak menggantikannya.

## Kriteria lulus (BT-10, direncanakan — bukan hasil)

| Ukuran | Target direncanakan |
|---|---|
| Error rate | < 1% (`http_req_failed`) |
| p99 | < 1500 ms |
| Connection error | 0 |

Threshold di skrip sudah memasang dua angka itu supaya run gagal dengan jelas
alih-alih bergeser diam-diam. **Status: belum pernah dijalankan; semua angka =
Not measured sampai ada run tercatat di `docs/hasil-testing/nfr/`.**
