package baseline

import (
	"strings"
	"testing"
)

// Item 5: the fuzzy phase previously compared one transcript token against
// the WHOLE keyword, so multi-word keywords could never match fuzzily and
// the baseline was artificially weaker than its own keyword lists. These
// tests pin the fixed behaviour — and the exact-phase behaviour must not
// regress while doing it.
//
// Fixture note: short single-word keywords (dada/anak/obat) fuzzy-match many
// common tokens at distance <= 2 — that is the PRE-EXISTING single-word
// behaviour and wins by intent priority (DARURAT first). The fixtures below
// deliberately avoid those collisions so they exercise the multi-word path.

func TestClassify_ExactPhraseMatchStillWins(t *testing.T) {
	cases := []struct {
		transcript string
		want       string
	}{
		{"tolong saya jatuh di kamar mandi", IntentDarurat},
		{"saya tidak bisa bangun", IntentDarurat},
		// "pusing"/"lemas" sit in BOTH darurat and gejala lists; intent
		// priority means DARURAT wins those overlaps BY DESIGN (false
		// negative on DARURAT is unacceptable).
		{"kepala saya pusing", IntentDarurat},
		{"saya lemes", IntentDarurat},
		// GEJALA keywords that are not in the darurat list.
		{"saya tidak enak badan", IntentGejala},
		{"sakit perud", IntentGejala}, // "sakit perut", 1 edit — and deliberately without "saya" (saya≈dada DARURAT quirk)
		{"jadwal obat saya kapan", IntentObat},
		{"tolong hubungi anak saya", IntentDarurat}, // priority: DARURAT's "tolong" wins
		{"cuaca hari ini cerah", IntentTidakDikenal},
	}
	for _, tc := range cases {
		if got := Classify(tc.transcript); got != tc.want {
			t.Errorf("Classify(%q) = %s, want %s", tc.transcript, got, tc.want)
		}
	}
}

func TestClassify_SingleWordFuzzyUnchanged(t *testing.T) {
	cases := []struct {
		transcript string
		want       string
	}{
		{"jatuhhh di kamar", IntentDarurat}, // "jatuh", 2 edits
		{"mualp sekali", IntentGejala},      // "mual", 1 edit — gejala-only keyword
		{"opat habis", IntentObat},          // "obat", 1 edit
		{"makan pagi ini", IntentTidakDikenal},
	}
	for _, tc := range cases {
		if got := Classify(tc.transcript); got != tc.want {
			t.Errorf("Classify(%q) = %s, want %s", tc.transcript, got, tc.want)
		}
	}
}

func TestClassify_MultiWordKeywordFuzzyMatchesWithOneMistypedWord(t *testing.T) {
	// "sakit perut" with one STT-noised word ("perud"): the exact Contains
	// phase fails, and the OLD fuzzy phase could never match a multi-word
	// keyword at all — so this returned TIDAK_DIKENAL. With the word-level
	// fix the baseline matches its own keyword list. (Fixture avoids "saya":
	// it fuzzy-collides with DARURAT's "dada" at distance 2 — a pre-existing
	// single-word quirk, see fuzzyKeywordMatch's doc comment.)
	if got := Classify("sakit perud pagi ini"); got != IntentGejala {
		t.Errorf("multi-word keyword with one mistyped word: got %s, want %s", got, IntentGejala)
	}

	// "tidak bisa bangun" with one STT-noised word ("bangunn").
	if got := Classify("tidak bisa bangunn di lantai"); got != IntentDarurat {
		t.Errorf("darurat multi-word fuzzy: got %s, want %s", got, IntentDarurat)
	}
}

func TestFuzzyKeywordMatch_GreedyInOrderSkipsFillers(t *testing.T) {
	// Greedy in-order semantics: filler tokens BETWEEN keyword words are
	// skipped ("tidak bisa [derau] bangun" is still a match), but keyword
	// words appearing OUT OF ORDER never match.
	if !fuzzyKeywordMatch(strings.Fields("tidak bisa apa bangun"), "tidak bisa bangun") {
		t.Error("filler tokens between keyword words must be skipped")
	}
	if fuzzyKeywordMatch(strings.Fields("bangun bisa tidak"), "tidak bisa bangun") {
		t.Error("keyword words out of order must not match")
	}
	if !fuzzyKeywordMatch(strings.Fields("tidak bisa bangun"), "tidak bisa bangun") {
		t.Error("in-order exact words must match")
	}
	if !fuzzyKeywordMatch(strings.Fields("tdiak bisa bangunn"), "tidak bisa bangun") {
		t.Error("each keyword word within tolerance must match in order")
	}
	if fuzzyKeywordMatch(strings.Fields("tidak"), "tidak bisa bangun") {
		t.Error("one keyword word alone must not satisfy a three-word keyword")
	}
}

func TestClassify_MultiWordKeywordFuzzyDoesNotOverfire(t *testing.T) {
	// "tidak bisa" alone (the third keyword word, bangun, never appears) must
	// not satisfy "tidak bisa bangun". (Fixture avoids "saya": it
	// fuzzy-collides with DARURAT's "dada" — see fuzzyKeywordMatch's doc.)
	if got := Classify("tidak bisa"); got != IntentTidakDikenal {
		t.Errorf("a partial multi-word match must not classify, got %s", got)
	}
}

func TestClassify_EmptyTranscript(t *testing.T) {
	if got := Classify("   "); got != IntentTidakDikenal {
		t.Errorf("empty transcript: got %s, want %s", got, IntentTidakDikenal)
	}
}
