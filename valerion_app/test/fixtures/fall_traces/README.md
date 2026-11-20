# Fixture rekaman jatuh (K-06) — BELUM ADA REKAMAN

Folder ini sengaja kosong selain file ini. **Jangan mengisi dengan data sintetis.**
Fixture harus berasal dari rekaman sensor nyata; data karangan akan membuat test paritas
terlihat lulus tanpa membuktikan apa pun.

Selama folder ini tidak berisi `expected.json`, kedua test di bawah ter-skip dengan alasan yang
tercetak — itu perilaku yang benar, bukan kegagalan:

- Dart: `valerion_app/test/fall_trace_parity_test.dart`
- Kotlin: `valerion_app/android/app/src/test/kotlin/id/valerion/app/NativeFallDetectorParityTest.kt`

Keduanya membaca **file yang sama** dari folder ini.

## Format CSV (sama dengan `tools/fall_replay.dart` — jangan membuat format kedua)

```
timestamp_ms,ax,ay,az,gx,gy,gz,label
```

- `ax/ay/az` dalam **m/s²** (termasuk gravitasi), `gx/gy/gz` dalam rad/s, boleh kosong.
- `label` = `fall` atau `nonfall`. Setiap rentetan label yang sama = satu episode.
- Direkam pada **50 Hz** (laju tetap sejak K-05). Rekaman 10/5 Hz hanya untuk analisis K-05 §5.

## Lima rekaman minimum

| File | Skenario |
|---|---|
| `normal_walk.csv` | berjalan biasa |
| `phone_dropped_table.csv` | ponsel jatuh dari meja |
| `fall_soft_carpet.csv` | jatuh ke alas empuk, lalu diam ≥ 10 detik |
| `fall_then_cancel.csv` | jatuh, lalu pengguna membatalkan hitung mundur |
| `fall_with_rotation.csv` | jatuh dengan rotasi badan |

## `expected.json` — diisi SETELAH CSV ada, tidak sebelumnya

```json
{
  "normal_walk.csv": [{"label": "nonfall", "verdict": "no_impact"}]
}
```

Satu entri per episode, urut sesuai isi file. `verdict` hanya salah satu dari:
`no_impact`, `impact_no_stillness`, `confirmed`, `confirmed_then_cancelled`.

`confirmed_then_cancelled` diperlakukan test sebagai `confirmed` di tingkat matematika:
pembatalan adalah aksi pengguna pada hitung mundur, bukan hasil deteksi.

Verdict ditetapkan dari apa yang **benar-benar terjadi** saat perekaman (dicatat di lembar uji),
bukan dari keluaran salah satu implementasi. Bila Dart dan Kotlin berbeda, yang benar adalah yang
sesuai Bab 3 (2,5 G / 0,3 G / 10 detik); jangan mengubah threshold supaya test lulus.

## Belum ada alat perekam

Per 2026-11-16 tidak ada kode di repo yang menulis sampel sensor ke file. Cara merekam masih
harus diputuskan (lihat `docs/to-do/kritis/K-06_native_fallback_parity.md` §8).
