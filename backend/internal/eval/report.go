package eval

import (
	"encoding/csv"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// RunMeta is everything needed to attribute and replay a run (AGENTS.md §6).
// Unknown values are written as "unknown" / "n/a" — never guessed.
type RunMeta struct {
	Timestamp         string  `json:"timestamp"` // UTC, RFC 3339
	Commit            string  `json:"commit"`
	Classifier        string  `json:"classifier"` // "llm" | "baseline"
	Input             string  `json:"input"`      // "gold" | "stt"
	ModelID           string  `json:"model_id"`
	Temperature       float64 `json:"temperature"`
	MaxTokens         int     `json:"max_tokens"`
	ThinkingLevel     string  `json:"thinking_level"`
	ProviderRouting   string  `json:"provider_routing"`
	PromptVersion     string  `json:"prompt_version"`
	PromptSHA256      string  `json:"prompt_sha256"`
	DatasetPath       string  `json:"dataset_path"`
	DatasetSHA256     string  `json:"dataset_sha256"`
	DatasetRows       int     `json:"dataset_rows"`
	STTEngine         string  `json:"stt_engine"`
	SpeakerID         string  `json:"speaker_id"`
	AcousticCondition string  `json:"acoustic_condition"`
	MaxRetries        int     `json:"max_retries"`
}

type Overall struct {
	ICA     float64 `json:"ica"`
	MacroF1 float64 `json:"macro_f1"`
	// Kappa is inter-rater agreement (ground_truth vs rater2_label). null
	// when there is no complete second rating — see KappaNote.
	Kappa           *float64 `json:"kappa"`
	KappaDefinition string   `json:"kappa_definition"`
	KappaNote       string   `json:"kappa_note"`
}

type LanguageMetrics struct {
	N        int                     `json:"n"`
	ICA      float64                 `json:"ica"`
	MacroF1  float64                 `json:"macro_f1"`
	PerClass map[string]ClassMetrics `json:"per_class"`
}

// ResultRow is one row as it appears in the report's lists.
type ResultRow struct {
	ID            string `json:"id"`
	GroundTruth   string `json:"ground_truth"`
	LanguageGroup string `json:"language_group"`
	Prediction    string `json:"prediction"`
	FailureClass  string `json:"failure_class,omitempty"`
	HTTPStatus    int    `json:"http_status,omitempty"`
	Attempts      int    `json:"attempts"`
	RawResponse   string `json:"raw_response"`
}

type Report struct {
	Run           RunMeta                    `json:"run"`
	Overall       Overall                    `json:"overall"`
	PerClass      map[string]ClassMetrics    `json:"per_class"`
	PerLanguage   map[string]LanguageMetrics `json:"per_language"`
	Confusion     map[string]map[string]int  `json:"confusion"`
	FailureCounts map[string]int             `json:"failure_counts"`
	// Failures: rows that produced NO label. Misclassified: rows that
	// produced a wrong label. Together they are every incorrect row.
	Failures      []ResultRow `json:"failures"`
	Misclassified []ResultRow `json:"misclassified"`
	RetriedRows   int         `json:"retried_rows"`
}

const kappaDefinition = "Cohen's kappa antara dua penilai manusia: ground_truth vs rater2_label. Bukan kesepakatan model vs ground truth."

func isFailureLabel(s string) bool { return strings.HasPrefix(s, "__") }

// BuildReport computes every metric block from the row results. Pure: the
// same inputs always give the same report (the timestamp lives in meta).
func BuildReport(meta RunMeta, ds *Dataset, results []RowResult) Report {
	pairs := make([]Pair, len(results))
	byLang := map[string][]Pair{}
	for i, r := range results {
		pairs[i] = Pair{GroundTruth: r.GroundTruth, Prediction: r.Prediction}
		byLang[r.LanguageGroup] = append(byLang[r.LanguageGroup], pairs[i])
	}
	pooled := Compute(pairs)

	rep := Report{
		Run:           meta,
		PerClass:      pooled.PerClass,
		PerLanguage:   map[string]LanguageMetrics{},
		Confusion:     pooled.Confusion,
		FailureCounts: map[string]int{},
		Failures:      []ResultRow{},
		Misclassified: []ResultRow{},
		Overall: Overall{
			ICA:             pooled.ICA,
			MacroF1:         pooled.MacroF1,
			KappaDefinition: kappaDefinition,
		},
	}
	for _, g := range LanguageGroups {
		lm := Compute(byLang[g])
		rep.PerLanguage[g] = LanguageMetrics{N: lm.N, ICA: lm.ICA, MacroF1: lm.MacroF1, PerClass: lm.PerClass}
	}

	for _, r := range results {
		if r.Attempts > 1 {
			rep.RetriedRows++
		}
		if r.Correct {
			continue
		}
		row := ResultRow{
			ID: r.ID, GroundTruth: r.GroundTruth, LanguageGroup: r.LanguageGroup,
			Prediction: r.Prediction, FailureClass: r.FailureClass, HTTPStatus: r.HTTPStatus,
			Attempts: r.Attempts, RawResponse: r.RawResponse,
		}
		if isFailureLabel(r.Prediction) {
			rep.FailureCounts[r.Prediction]++
			rep.Failures = append(rep.Failures, row)
		} else {
			rep.Misclassified = append(rep.Misclassified, row)
		}
	}

	// Inter-rater kappa: only when EVERY row has a second rating. A partial
	// second rating would describe a different (smaller) sample than the one
	// every other number in this report is computed on.
	var gt, r2 []string
	missing := 0
	for _, row := range ds.Rows {
		if row.Rater2Label == "" {
			missing++
			continue
		}
		gt = append(gt, row.GroundTruth)
		r2 = append(r2, row.Rater2Label)
	}
	switch {
	case missing == len(ds.Rows):
		rep.Overall.KappaNote = "tidak dihitung: tidak ada rater kedua (kolom rater2_label kosong di semua baris)"
	case missing > 0:
		rep.Overall.KappaNote = fmt.Sprintf("tidak dihitung: rater2_label kosong pada %d dari %d baris", missing, len(ds.Rows))
	default:
		if k, ok := CohenKappa(gt, r2); ok {
			rep.Overall.Kappa = &k
			rep.Overall.KappaNote = fmt.Sprintf("dihitung dari %d baris", len(gt))
		} else {
			rep.Overall.KappaNote = "tidak terdefinisi (kesepakatan kebetulan = 1)"
		}
	}
	return rep
}

// WriteReport writes <dir>/<timestamp>_<classifier>_<input>_run.json and the
// per-row _rows.csv next to it. Transcripts are NOT copied into either file
// (join on id with the dataset); raw model responses are.
func WriteReport(dir string, rep Report, results []RowResult) (jsonPath, csvPath string, err error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", "", fmt.Errorf("create output dir: %w", err)
	}
	ts, err := time.Parse(time.RFC3339, rep.Run.Timestamp)
	if err != nil {
		return "", "", fmt.Errorf("run timestamp: %w", err)
	}
	base := fmt.Sprintf("%s_%s_%s", ts.UTC().Format("20060102T150405Z"), rep.Run.Classifier, rep.Run.Input)
	jsonPath = filepath.Join(dir, base+"_run.json")
	csvPath = filepath.Join(dir, base+"_rows.csv")

	body, err := json.MarshalIndent(rep, "", "  ")
	if err != nil {
		return "", "", fmt.Errorf("encode report: %w", err)
	}
	if err := os.WriteFile(jsonPath, append(body, '\n'), 0o644); err != nil {
		return "", "", fmt.Errorf("write report: %w", err)
	}

	f, err := os.Create(csvPath)
	if err != nil {
		return "", "", fmt.Errorf("create rows csv: %w", err)
	}
	defer f.Close()
	w := csv.NewWriter(f)
	_ = w.Write([]string{"id", "ground_truth", "language_group", "input", "prediction", "correct",
		"failure_class", "http_status", "attempts", "latency_ms", "raw_response"})
	for _, r := range results {
		_ = w.Write([]string{r.ID, r.GroundTruth, r.LanguageGroup, rep.Run.Input, r.Prediction,
			strconv.FormatBool(r.Correct), r.FailureClass, strconv.Itoa(r.HTTPStatus),
			strconv.Itoa(r.Attempts), strconv.FormatInt(r.LatencyMS, 10), r.RawResponse})
	}
	w.Flush()
	if err := w.Error(); err != nil {
		return "", "", fmt.Errorf("write rows csv: %w", err)
	}
	return jsonPath, csvPath, nil
}
