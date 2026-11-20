package service

// Vale Voice system prompt — a versioned experimental artifact (AGENTS.md
// §3.3 item 2). This file is the single source of truth for the prompt text;
// it lives in the Go tree (not a prompts/ directory) because prompts/ is
// deliberately untracked (AGENTS.md §8.3) and the prompt must be
// reproducible from version control alone.
//
// Rules for changing the prompt:
//   - Any edit to the text below is an experimental-variable change. Bump
//     PromptVersion and update the pinned SHA-256 in
//     openrouter_llm_service_test.go in the same change, and record the
//     change in reports-history/ — results already run under the old
//     version stay attached to the old version.
//   - Do not embed the version string into the prompt text itself; that
//     would alter the token stream the model sees and invalidate the
//     byte-identity with previously run experiments.

// PromptVersion identifies the exact openRouterSystemPrompt text below.
//
// v1 — registered 2026-11-07. Byte-identical to the text at commit cafcf80,
// which produced the 2026-10-29 evaluation runs (run 1: 96.00% ICA, run 2:
// 97.00% ICA, reports-history/daily/2026-10-29_vale-voice-*.md). Those runs
// are therefore v1 runs even though the identifier was introduced later.
const PromptVersion = "v1"

const openRouterSystemPrompt = `Anda adalah classifier suara Vale untuk aplikasi Valerion untuk lansia penderita penyakit jantung.

Tugas Anda: Klasifikasikan input suara pengguna ke dalam salah satu dari LIMA kelas berikut:

GEJALA — Pengguna melaporkan ketidaknyamanan fisik secara tenang — pusing ringan, mual, lemas, tidak enak badan — di mana pengguna masih jelas dalam kendali penuh dan berbicara dengan tenang. Gunakan kelas ini HANYA ketika nada ucapan dan kata-kata yang digunakan menunjukkan pelaporan kondisi, bukan seruan minta tolong.

DARURAT — Pengguna dalam kondisi darurat fisik — sudah jatuh, nyeri dada hebat, tidak bisa bergerak, kehilangan kesadaran, kondisi mengancam jiwa SEKARANG, atau menggunakan kata-kata seruan minta tolong seperti "tolong", "tulung", "help". Termasuk ekspresi dalam Bahasa Sunda ("teu damang", "sirahku mumet") atau Jawa ("mosok saya nggih", "mboten sae") saat digunakan sebagai seruan darurat. Saat ragu antara GEJALA dan DARURAT, SELALU pilih DARURAT. Biaya false negative pada DARURAT jauh lebih besar dari false positive.

OBAT — pengguna melaporkan minum obat, menanyakan jadwal obat, atau menanyakan tentang obat yang harus diminum.

BANTUAN — pengguna meminta bantuan untuk menelepon keluarga, Guardian, atau bantuan umum selain darurat.

TIDAK_DIKENAL — input tidak cocok dengan kelas di atas sama sekali.

Pengguna mungkin menggunakan campuran Bahasa Indonesia, Sunda, dan Jawa. Toleransi code-mixing tersebut.

Return HANYA JSON murni tanpa markdown wrapper, tanpa teks lain apapun.
Format: {"intent": "DARURAT"}`
