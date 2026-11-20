// Command eval is the Bab 4 evaluation harness for the Vale Voice intent
// classifier. It runs either the production LLM classifier or the keyword
// baseline over the labelled phrase dataset and writes a JSON report plus a
// per-row CSV. It is a one-off tool — never run as part of the server.
//
//	go run ./cmd/eval --llm --dataset testdata/voice_eval_phrases.csv \
//	    --out ../reports-history/eval --commit <git commit hash>
//
// Run it twice with identical flags, once with and once without --llm: the
// LLM-vs-baseline comparison is only valid on the identical dataset (the
// dataset SHA-256 in both reports must match).
//
// The harness REFUSES to run (exit 1) on a dataset that violates the
// evaluation protocol. That is deliberate: it is what keeps the dataset from
// drifting silently between runs. See internal/eval/dataset.go.
package main

import (
	"context"
	"flag"
	"fmt"
	"os"
	"runtime/debug"
	"sort"
	"strings"
	"time"

	"github.com/joho/godotenv"

	"github.com/angelique/valerion-backend/internal/classifier/baseline"
	"github.com/angelique/valerion-backend/internal/eval"
	"github.com/angelique/valerion-backend/internal/service"
)

// llmClassifier adapts the production classifier to eval.Classifier. It is
// the same ClassifyIntent the server calls — one code path, so the numbers
// describe the deployed system.
type llmClassifier struct{ svc *service.OpenRouterLLMService }

func (c llmClassifier) Classify(ctx context.Context, transcript string) (string, string, error) {
	res, err := c.svc.ClassifyIntent(ctx, transcript)
	if err != nil {
		return "", "", err
	}
	return res.Intent, res.RawResponse, nil
}

type baselineClassifier struct{}

func (baselineClassifier) Classify(_ context.Context, transcript string) (string, string, error) {
	return baseline.Classify(transcript), "", nil
}

func main() {
	useLLM := flag.Bool("llm", false, "classify with the OpenRouter LLM instead of the keyword baseline (needs OPENROUTER_API_KEY; costs apply)")
	datasetPath := flag.String("dataset", "", "path to the phrase dataset CSV (schema v2)")
	outDir := flag.String("out", "../reports-history/eval", "directory for the run JSON + rows CSV")
	commit := flag.String("commit", "", "git commit hash of the code under test (recorded as-is; \"unknown\" when omitted and not embedded in the binary)")
	input := flag.String("input", eval.InputGold, "which transcript column to classify: gold | stt")
	sttEngine := flag.String("stt-engine", "", "STT engine and version that produced stt_transcript (required with --input stt)")
	validateOnly := flag.Bool("validate-only", false, "only load and validate the dataset, then exit")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "usage: eval [--llm] --dataset <phrases.csv> [--out dir] [--commit hash] [--input gold|stt]")
		flag.PrintDefaults()
	}
	flag.Parse()
	if *datasetPath == "" && flag.NArg() > 0 {
		*datasetPath = flag.Arg(0) // old positional form
	}
	if *datasetPath == "" {
		flag.Usage()
		os.Exit(2)
	}
	if *input != eval.InputGold && *input != eval.InputSTT {
		fatalf("--input must be %q or %q", eval.InputGold, eval.InputSTT)
	}
	if *input == eval.InputSTT && *sttEngine == "" {
		fatalf("--input stt requires --stt-engine (engine + version), so the run records what produced the transcripts")
	}

	ds, err := eval.LoadDataset(*datasetPath)
	if err != nil {
		fatalf("%v", err)
	}
	for _, w := range ds.Warnings {
		fmt.Fprintln(os.Stderr, "peringatan dataset:", w)
	}
	fmt.Printf("Dataset: %s\n  sha256: %s\n  baris : %d\n", ds.Path, ds.SHA256, len(ds.Rows))

	if violations := ds.Validate(); len(violations) > 0 {
		fmt.Fprintf(os.Stderr, "\nDATASET TIDAK MEMENUHI PROTOKOL EVALUASI — %d pelanggaran. Run ditolak.\n", len(violations))
		for _, v := range violations {
			fmt.Fprintln(os.Stderr, "  -", v)
		}
		os.Exit(1)
	}
	fmt.Println("  validasi protokol: lulus")
	if *validateOnly {
		return
	}

	meta := eval.RunMeta{
		Timestamp:         time.Now().UTC().Format(time.RFC3339),
		Commit:            resolveCommit(*commit),
		Classifier:        "baseline",
		Input:             *input,
		ModelID:           "n/a",
		ThinkingLevel:     "n/a",
		ProviderRouting:   "n/a",
		PromptVersion:     "n/a",
		PromptSHA256:      "n/a",
		DatasetPath:       ds.Path,
		DatasetSHA256:     ds.SHA256,
		DatasetRows:       len(ds.Rows),
		STTEngine:         "n/a (gold transcripts)",
		SpeakerID:         joinDistinct(ds.Rows, func(r eval.Row) string { return r.SpeakerID }),
		AcousticCondition: joinDistinct(ds.Rows, func(r eval.Row) string { return r.AcousticCondition }),
	}
	if *input == eval.InputSTT {
		meta.STTEngine = *sttEngine
	}

	var classifier eval.Classifier = baselineClassifier{}
	cfg := eval.RunConfig{Input: *input}
	if *useLLM {
		// Unlike cmd/server, this harness never goes through internal/config,
		// so it loads .env itself.
		_ = godotenv.Load()
		key := os.Getenv("OPENROUTER_API_KEY")
		if key == "" {
			fatalf("OPENROUTER_API_KEY is not set")
		}
		svc := service.NewOpenRouterLLMService(key, os.Getenv("OPENROUTER_BASE_URL"), os.Getenv("OPENROUTER_MODEL"))
		classifier = llmClassifier{svc}

		p := svc.Params()
		meta.Classifier = "llm"
		meta.ModelID = p.ModelID
		meta.Temperature = p.Temperature
		meta.MaxTokens = p.MaxTokens
		// Reported as what is actually sent. OpenRouter's unified reasoning
		// parameter has no "minimal" level, so reasoning is switched off.
		meta.ThinkingLevel = "disabled (reasoning.enabled=false)"
		if p.ReasoningEnabled {
			meta.ThinkingLevel = "enabled"
		}
		meta.ProviderRouting = "not pinned (OpenRouter default routing)"
		meta.PromptVersion = p.PromptVersion
		meta.PromptSHA256 = p.PromptSHA256

		// ~1.2 s between rows keeps a 100-row run under OpenRouter's
		// per-minute limit. Only transient infrastructure failures are
		// retried (see eval.Run); model failures never are.
		cfg.Pacing = 1200 * time.Millisecond
		cfg.MaxRetries = 2
		cfg.RetryBackoff = 5 * time.Second
	}
	meta.MaxRetries = cfg.MaxRetries

	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Minute)
	defer cancel()
	results, err := eval.Run(ctx, classifier, ds.Rows, cfg)
	if err != nil {
		fatalf("%v", err)
	}

	report := eval.BuildReport(meta, ds, results)
	jsonPath, csvPath, err := eval.WriteReport(*outDir, report, results)
	if err != nil {
		fatalf("%v", err)
	}
	printSummary(report)
	fmt.Printf("\nLaporan : %s\nPer baris: %s\n", jsonPath, csvPath)
}

// resolveCommit never invents a value: the flag, else the revision the Go
// toolchain embedded at build time, else "unknown". It does not run git.
func resolveCommit(flagValue string) string {
	if flagValue != "" {
		return flagValue
	}
	if info, ok := debug.ReadBuildInfo(); ok {
		for _, s := range info.Settings {
			if s.Key == "vcs.revision" && s.Value != "" {
				return s.Value
			}
		}
	}
	return "unknown"
}

func joinDistinct(rows []eval.Row, pick func(eval.Row) string) string {
	set := map[string]bool{}
	for _, r := range rows {
		if s := pick(r); s != "" {
			set[s] = true
		}
	}
	out := make([]string, 0, len(set))
	for s := range set {
		out = append(out, s)
	}
	sort.Strings(out)
	return strings.Join(out, ",")
}

// printSummary writes metrics only — never phrases or transcripts — to
// stdout. Everything else is in the report files.
func printSummary(r eval.Report) {
	fmt.Printf("\nClassifier: %s | input: %s | model: %s | prompt: %s | commit: %s\n",
		r.Run.Classifier, r.Run.Input, r.Run.ModelID, r.Run.PromptVersion, r.Run.Commit)

	cols := append([]string{}, eval.Classes...)
	var failureCols []string
	for label := range r.FailureCounts {
		failureCols = append(failureCols, label)
	}
	sort.Strings(failureCols)
	cols = append(cols, failureCols...)

	fmt.Println("\nConfusion matrix (baris = ground truth, kolom = prediksi)")
	fmt.Printf("%-15s", "")
	for _, c := range cols {
		fmt.Printf("%-16s", c)
	}
	fmt.Println()
	for _, gt := range eval.Classes {
		fmt.Printf("%-15s", gt)
		for _, c := range cols {
			fmt.Printf("%-16d", r.Confusion[gt][c])
		}
		fmt.Println()
	}

	fmt.Printf("\nICA: %.4f   macro-F1: %.4f\n", r.Overall.ICA, r.Overall.MacroF1)
	if r.Overall.Kappa != nil {
		fmt.Printf("Kappa antar-penilai: %.4f (%s)\n", *r.Overall.Kappa, r.Overall.KappaNote)
	} else {
		fmt.Printf("Kappa antar-penilai: null — %s\n", r.Overall.KappaNote)
	}

	d := r.PerClass["DARURAT"]
	fmt.Printf("\nDARURAT  recall=%.4f  precision=%.4f  f1=%.4f  (support %d)\n", d.Recall, d.Precision, d.F1, d.Support)

	fmt.Println("\nPer kelas")
	for _, c := range eval.Classes {
		m := r.PerClass[c]
		fmt.Printf("  %-15s precision=%.4f recall=%.4f f1=%.4f support=%d\n", c, m.Precision, m.Recall, m.F1, m.Support)
	}

	fmt.Println("\nPer kelompok bahasa")
	for _, g := range eval.LanguageGroups {
		lm := r.PerLanguage[g]
		dl := lm.PerClass["DARURAT"]
		fmt.Printf("  %-10s n=%-3d ICA=%.4f macro-F1=%.4f DARURAT-recall=%.4f\n", g, lm.N, lm.ICA, lm.MacroF1, dl.Recall)
	}

	fmt.Printf("\nGagal diklasifikasi: %d baris", len(r.Failures))
	for _, label := range failureCols {
		fmt.Printf("  %s=%d", label, r.FailureCounts[label])
	}
	fmt.Printf("\nSalah label: %d baris | baris yang di-retry: %d\n", len(r.Misclassified), r.RetriedRows)
}

func fatalf(format string, a ...any) {
	fmt.Fprintf(os.Stderr, format+"\n", a...)
	os.Exit(1)
}
