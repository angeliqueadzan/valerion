// Command eval runs the baseline fuzzy-matching classifier against a CSV
// of labeled test phrases and prints a confusion matrix plus per-class
// accuracy/recall/precision, for Bab 4 evaluation comparison against the
// LLM classifier. This is a one-off tool — it is never run as part of the
// server. See AGENTS.md <baseline-classifier> and <eval-targets>.
package main

import (
	"context"
	"encoding/csv"
	"flag"
	"fmt"
	"os"
	"sort"
	"time"

	"github.com/angelique/valerion-backend/internal/classifier/baseline"
	"github.com/angelique/valerion-backend/internal/service"
)

var intentClasses = []string{
	baseline.IntentDarurat,
	baseline.IntentObat,
	baseline.IntentBantuan,
	baseline.IntentTidakDikenal,
	baseline.IntentGejala,
}

func main() {
	useLLM := flag.Bool("llm", false, "classify with the OpenRouter LLM instead of the baseline (needs OPENROUTER_API_KEY)")
	flag.Usage = func() {
		fmt.Fprintln(os.Stderr, "usage: eval [--llm] <path-to-test-phrases.csv>")
		fmt.Fprintln(os.Stderr, "CSV columns: transcript,ground_truth")
		fmt.Fprintln(os.Stderr, "Without --llm the baseline keyword classifier runs (offline, free).")
		fmt.Fprintln(os.Stderr, "With --llm each row calls OpenRouter once (needs OPENROUTER_API_KEY env; costs apply).")
		flag.PrintDefaults()
	}
	flag.Parse()
	if flag.NArg() < 1 {
		flag.Usage()
		os.Exit(1)
	}

	inputs, err := loadCSV(flag.Arg(0))
	if err != nil {
		fmt.Fprintf(os.Stderr, "failed to load CSV: %v\n", err)
		os.Exit(1)
	}

	var results []baseline.EvalResult
	if *useLLM {
		results = classifyLLM(inputs)
	} else {
		results = baseline.ClassifyBatch(inputs)
	}
	printConfusionMatrix(results)
	printMetrics(results)
}

// classifyLLM runs the same rows through the production LLM classifier so
// Bab 4 can compare it apple-to-apple against the baseline matrix above.
// One API call per row — watch cost/latency on large CSVs.
//
// Pacing: ~1.2 s sleep after every row (not before the first) keeps the run
// under OpenRouter's per-minute rate limit; a row that still fails is
// retried up to 2x with a 5 s backoff before being recorded as failed.
// Harness-only behaviour — classification logic, prompt, and determinism
// constants in openrouter_llm_service.go are untouched.
func classifyLLM(inputs []baseline.EvalInput) []baseline.EvalResult {
	key := os.Getenv("OPENROUTER_API_KEY")
	if key == "" {
		fmt.Fprintln(os.Stderr, "OPENROUTER_API_KEY is not set")
		os.Exit(1)
	}
	llm := service.NewOpenRouterLLMService(key, os.Getenv("OPENROUTER_BASE_URL"), os.Getenv("OPENROUTER_MODEL"))
	// Generous overall deadline: 100 rows x (~1.2 s pacing + API latency +
	// possible 2x5 s retries) comfortably fits in 15 minutes.
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Minute)
	defer cancel()

	const (
		rowPacing     = 1200 * time.Millisecond
		maxRetries    = 2
		retryBackoff  = 5 * time.Second
		failedPredict = "ERROR"
	)

	results := make([]baseline.EvalResult, 0, len(inputs))
	for i, in := range inputs {
		predicted := failedPredict
		var lastErr error
		for attempt := 0; attempt <= maxRetries; attempt++ {
			if attempt > 0 {
				time.Sleep(retryBackoff)
			}
			res, err := llm.ClassifyIntent(ctx, in.Transcript, nil)
			if err == nil {
				predicted = res.Intent
				lastErr = nil
				break
			}
			lastErr = err
		}
		if lastErr != nil {
			fmt.Fprintf(os.Stderr, "row %q: %v (after %d attempts)\n", in.Transcript, lastErr, maxRetries+1)
		}
		results = append(results, baseline.EvalResult{
			Transcript:  in.Transcript,
			GroundTruth: in.GroundTruth,
			Predicted:   predicted,
			Correct:     predicted == in.GroundTruth,
		})
		if i < len(inputs)-1 {
			time.Sleep(rowPacing)
		}
	}
	return results
}

func loadCSV(path string) ([]baseline.EvalInput, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()

	r := csv.NewReader(f)
	records, err := r.ReadAll()
	if err != nil {
		return nil, err
	}

	var inputs []baseline.EvalInput
	for i, row := range records {
		if i == 0 && len(row) >= 2 && row[0] == "transcript" {
			continue // header
		}
		if len(row) < 2 {
			continue
		}
		inputs = append(inputs, baseline.EvalInput{Transcript: row[0], GroundTruth: row[1]})
	}
	return inputs, nil
}

func printConfusionMatrix(results []baseline.EvalResult) {
	matrix := map[string]map[string]int{}
	for _, c := range intentClasses {
		matrix[c] = map[string]int{}
		for _, p := range intentClasses {
			matrix[c][p] = 0
		}
	}

	for _, r := range results {
		if _, ok := matrix[r.GroundTruth]; !ok {
			matrix[r.GroundTruth] = map[string]int{}
		}
		matrix[r.GroundTruth][r.Predicted]++
	}

	fmt.Println("Confusion Matrix (rows = ground truth, columns = predicted)")
	fmt.Printf("%-15s", "")
	for _, p := range intentClasses {
		fmt.Printf("%-15s", p)
	}
	fmt.Println()

	for _, gt := range intentClasses {
		fmt.Printf("%-15s", gt)
		for _, p := range intentClasses {
			fmt.Printf("%-15d", matrix[gt][p])
		}
		fmt.Println()
	}
	fmt.Println()
}

func printMetrics(results []baseline.EvalResult) {
	correct := 0
	tp := map[string]int{}
	fp := map[string]int{}
	fn := map[string]int{}

	for _, r := range results {
		if r.Correct {
			correct++
			tp[r.GroundTruth]++
		} else {
			fn[r.GroundTruth]++
			fp[r.Predicted]++
		}
	}

	accuracy := 0.0
	if len(results) > 0 {
		accuracy = float64(correct) / float64(len(results)) * 100
	}
	fmt.Printf("Overall Accuracy: %.2f%% (%d/%d)\n\n", accuracy, correct, len(results))

	fmt.Println("Per-class Precision / Recall")
	classes := append([]string{}, intentClasses...)
	sort.Strings(classes)
	for _, c := range classes {
		precision := 0.0
		if tp[c]+fp[c] > 0 {
			precision = float64(tp[c]) / float64(tp[c]+fp[c]) * 100
		}
		recall := 0.0
		if tp[c]+fn[c] > 0 {
			recall = float64(tp[c]) / float64(tp[c]+fn[c]) * 100
		}
		fmt.Printf("  %-15s precision=%.2f%%  recall=%.2f%%\n", c, precision, recall)
	}
}
