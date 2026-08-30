// Command eval runs the baseline fuzzy-matching classifier against a CSV
// of labeled test phrases and prints a confusion matrix plus per-class
// accuracy/recall/precision, for Bab 4 evaluation comparison against the
// LLM classifier. This is a one-off tool — it is never run as part of the
// server. See AGENTS.md <baseline-classifier> and <eval-targets>.
package main

import (
	"encoding/csv"
	"fmt"
	"os"
	"sort"

	"github.com/angelique/valerion-backend/internal/classifier/baseline"
)

var intentClasses = []string{
	baseline.IntentDarurat,
	baseline.IntentObat,
	baseline.IntentBantuan,
	baseline.IntentTidakDikenal,
	baseline.IntentGejala,
}

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: eval <path-to-test-phrases.csv>")
		fmt.Fprintln(os.Stderr, "CSV columns: transcript,ground_truth")
		os.Exit(1)
	}

	inputs, err := loadCSV(os.Args[1])
	if err != nil {
		fmt.Fprintf(os.Stderr, "failed to load CSV: %v\n", err)
		os.Exit(1)
	}

	results := baseline.ClassifyBatch(inputs)
	printConfusionMatrix(results)
	printMetrics(results)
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
