// Package baseline provides a keyword-matching classifier for use in
// Bab 4 evaluation only. It must never be called from production request
// paths. See AGENTS.md <baseline-classifier> section.
package baseline

import "strings"

const (
	IntentDarurat      = "DARURAT"
	IntentObat         = "OBAT"
	IntentBantuan      = "BANTUAN"
	IntentTidakDikenal = "TIDAK_DIKENAL"
	IntentGejala       = "GEJALA"

	levenshteinTolerance = 2
)

var daruratKeywords = []string{
	"jatuh", "tolong", "tulung", "tidak bisa bangun", "ora iso tangi",
	"ora kuat", "sesak", "sesek", "nyeri", "dada", "dadaku", "pusing", "mumet",
	"semaput", "pingsan", "kapiuhan", "lemas", "lemes", "teu tiasa", "murag",
	"abdi murag", "lieur", "nangtung", "help", "darurat",
}

var obatKeywords = []string{
	"obat", "minum obat", "obate", "ngombe obat", "nginum obat", "skip obat",
	"lewati obat", "jadwal obat", "bisoprolol", "amlodipine", "metformin",
	"sudah minum", "wis ngombe", "parantos nginum", "teu kedah nginum",
	"ingatkan obat", "kapan obat",
}

var bantuanKeywords = []string{
	"hubungi", "telepon", "telpon", "panggil", "anak", "pendamping", "guardian",
	"ndang telpon", "celukna", "talepon", "sambungkan",
}

var gejalaKeywords = []string{
	"pusing", "mual", "lemas", "tidak enak badan", "sakit perut", "sakit kaki",
	"kaki bengkak", "mumet", "lieur", "lemes", "ora kepenak", "kurang sehat",
}

// intentPriority is checked in order — DARURAT wins any overlap (e.g.
// "pusing" appears in both DARURAT and GEJALA keyword lists; a false
// negative on DARURAT is unacceptable, a false positive is not).
var intentPriority = []struct {
	intent   string
	keywords []string
}{
	{IntentDarurat, daruratKeywords},
	{IntentGejala, gejalaKeywords},
	{IntentObat, obatKeywords},
	{IntentBantuan, bantuanKeywords},
}

// Classify returns the intent label for a given STT transcript using
// keyword matching with Levenshtein distance tolerance of 2.
// This is the non-LLM baseline for comparative evaluation in Bab 4.
func Classify(transcript string) string {
	normalized := normalize(transcript)
	if normalized == "" {
		return IntentTidakDikenal
	}

	words := strings.Fields(normalized)

	for _, group := range intentPriority {
		for _, kw := range group.keywords {
			if strings.Contains(normalized, kw) {
				return group.intent
			}
		}
	}

	for _, group := range intentPriority {
		for _, kw := range group.keywords {
			for _, w := range words {
				if levenshtein(w, kw) <= levenshteinTolerance {
					return group.intent
				}
			}
		}
	}

	return IntentTidakDikenal
}

func normalize(s string) string {
	return strings.TrimSpace(strings.ToLower(s))
}

// levenshtein computes the edit distance between a and b.
func levenshtein(a, b string) int {
	ra, rb := []rune(a), []rune(b)
	la, lb := len(ra), len(rb)

	if la == 0 {
		return lb
	}
	if lb == 0 {
		return la
	}

	prev := make([]int, lb+1)
	curr := make([]int, lb+1)
	for j := 0; j <= lb; j++ {
		prev[j] = j
	}

	for i := 1; i <= la; i++ {
		curr[0] = i
		for j := 1; j <= lb; j++ {
			cost := 1
			if ra[i-1] == rb[j-1] {
				cost = 0
			}
			del := prev[j] + 1
			ins := curr[j-1] + 1
			sub := prev[j-1] + cost
			curr[j] = min3(del, ins, sub)
		}
		prev, curr = curr, prev
	}
	return prev[lb]
}

func min3(a, b, c int) int {
	m := a
	if b < m {
		m = b
	}
	if c < m {
		m = c
	}
	return m
}

// EvalInput is one labeled test phrase for the Bab 4 evaluation protocol.
// LanguageGroup is one of BI_BAKU, JAWA_MIX, SUNDA_MIX per CLAUDE.md §7 —
// empty when the dataset predates that column.
type EvalInput struct {
	Transcript    string
	GroundTruth   string
	LanguageGroup string
}

// EvalResult pairs a classification against its ground truth for confusion
// matrix calculation.
type EvalResult struct {
	Transcript    string
	GroundTruth   string
	Predicted     string
	Correct       bool
	LanguageGroup string
}

// ClassifyBatch runs Classify on a slice of transcripts and returns
// results alongside ground-truth labels for confusion matrix calculation.
// Used only for Bab 4 evaluation runs — never called in production.
func ClassifyBatch(inputs []EvalInput) []EvalResult {
	results := make([]EvalResult, len(inputs))
	for i, in := range inputs {
		predicted := Classify(in.Transcript)
		results[i] = EvalResult{
			Transcript:    in.Transcript,
			GroundTruth:   in.GroundTruth,
			Predicted:     predicted,
			Correct:       predicted == in.GroundTruth,
			LanguageGroup: in.LanguageGroup,
		}
	}
	return results
}
