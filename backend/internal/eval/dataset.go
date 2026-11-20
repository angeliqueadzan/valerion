// Package eval is the Bab 4 evaluation harness for the Vale Voice intent
// classifier: dataset loading + validation, metrics, and run reports.
// It is used only by cmd/eval — never by the server.
package eval

import (
	"bytes"
	"crypto/sha256"
	"encoding/csv"
	"encoding/hex"
	"fmt"
	"os"
	"regexp"
	"strings"
)

// Classes is the closed label set, in the order used for every table.
var Classes = []string{"DARURAT", "OBAT", "BANTUAN", "GEJALA", "TIDAK_DIKENAL"}

// LanguageGroups and their required sizes (protocol: 34 / 33 / 33).
var LanguageGroups = []string{"BI_BAKU", "JAWA_MIX", "SUNDA_MIX"}

// Composition rules of the evaluation protocol (K-08 §3, AGENTS.md §7).
// The harness checks them; it never assumes them.
const (
	requiredRows     = 100
	requiredPerClass = 20
	// Proposed threshold, to be agreed with the supervisor: at most this
	// many of the 20 DARURAT phrases may contain an explicit help keyword.
	// Above it, the class can be won by keyword matching alone, which would
	// make "LLM beats the keyword baseline" indefensible.
	maxDaruratHelpKeyword = 8
)

var requiredPerLanguage = map[string]int{"BI_BAKU": 34, "JAWA_MIX": 33, "SUNDA_MIX": 33}

var helpKeyword = regexp.MustCompile(`(?i)\b(tolong|tulung|help)\b`)

// Row is one labelled phrase (dataset schema v2).
type Row struct {
	ID                string
	GroundTruth       string
	LanguageGroup     string
	GoldTranscript    string // human transcript
	STTTranscript     string // speech-to-text output; empty for gold-only runs
	SpeakerID         string
	AcousticCondition string
	Rater2Label       string // second human rater; empty when there is none
	Notes             string
}

// Dataset is an immutable, hashed evaluation input.
type Dataset struct {
	Path     string
	SHA256   string // of the file bytes, recorded in every run
	Rows     []Row
	Legacy   bool // read from the old `transcript,ground_truth[,language_group]` header
	Warnings []string
}

// LoadDataset reads schema v2:
//
//	id,ground_truth,language_group,gold_transcript,stt_transcript,speaker_id,acoustic_condition,rater2_label,notes
//
// Columns are located by header name, so their order does not matter. The
// legacy header `transcript,ground_truth[,language_group]` is still readable
// (transcript -> gold_transcript, ids synthesised as R001...) so an old file
// can be inspected and validated — it will not pass Validate.
func LoadDataset(path string) (*Dataset, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read dataset: %w", err)
	}
	sum := sha256.Sum256(raw)
	ds := &Dataset{Path: path, SHA256: hex.EncodeToString(sum[:])}

	r := csv.NewReader(bytes.NewReader(bytes.TrimPrefix(raw, []byte("\xef\xbb\xbf"))))
	r.FieldsPerRecord = -1
	records, err := r.ReadAll()
	if err != nil {
		return nil, fmt.Errorf("parse dataset csv: %w", err)
	}
	if len(records) == 0 {
		return nil, fmt.Errorf("dataset is empty")
	}

	col := map[string]int{}
	for i, name := range records[0] {
		col[strings.ToLower(strings.TrimSpace(name))] = i
	}
	if _, ok := col["ground_truth"]; !ok {
		return nil, fmt.Errorf("dataset has no header row with a ground_truth column")
	}
	goldCol := "gold_transcript"
	if _, ok := col[goldCol]; !ok {
		if _, legacy := col["transcript"]; !legacy {
			return nil, fmt.Errorf("dataset has neither a gold_transcript nor a transcript column")
		}
		goldCol = "transcript"
		ds.Legacy = true
		ds.Warnings = append(ds.Warnings,
			"legacy header (transcript,ground_truth[,language_group]): read as gold_transcript, ids synthesised, stt/speaker/acoustic columns empty")
	}

	get := func(rec []string, name string) string {
		i, ok := col[name]
		if !ok || i >= len(rec) {
			return ""
		}
		return strings.TrimSpace(rec[i])
	}
	for n, rec := range records[1:] {
		if len(rec) == 1 && strings.TrimSpace(rec[0]) == "" {
			continue // blank line
		}
		row := Row{
			ID:                get(rec, "id"),
			GroundTruth:       get(rec, "ground_truth"),
			LanguageGroup:     get(rec, "language_group"),
			GoldTranscript:    get(rec, goldCol),
			STTTranscript:     get(rec, "stt_transcript"),
			SpeakerID:         get(rec, "speaker_id"),
			AcousticCondition: get(rec, "acoustic_condition"),
			Rater2Label:       get(rec, "rater2_label"),
			Notes:             get(rec, "notes"),
		}
		if ds.Legacy && row.ID == "" {
			row.ID = fmt.Sprintf("R%03d", n+1)
		}
		ds.Rows = append(ds.Rows, row)
	}
	return ds, nil
}

func isClass(s string) bool {
	for _, c := range Classes {
		if c == s {
			return true
		}
	}
	return false
}

func normalizePhrase(s string) string {
	return strings.Join(strings.Fields(strings.ToLower(s)), " ")
}

// Validate returns every violation of the protocol, in a stable order. An
// empty result means the dataset may be used for a run. The harness refuses
// to run otherwise: that is what stops the dataset from drifting silently
// between runs.
func (d *Dataset) Validate() []string {
	var v []string
	add := func(format string, a ...any) { v = append(v, fmt.Sprintf(format, a...)) }

	// Structural checks, per row.
	seenID := map[string]bool{}
	seenPhrase := map[string]string{}
	for i, r := range d.Rows {
		where := fmt.Sprintf("baris %d (id=%q)", i+2, r.ID)
		if r.ID == "" {
			add("%s: id kosong", where)
		} else if seenID[r.ID] {
			add("%s: id duplikat", where)
		}
		seenID[r.ID] = true
		if !isClass(r.GroundTruth) {
			add("%s: ground_truth %q bukan salah satu dari lima kelas", where, r.GroundTruth)
		}
		if _, ok := requiredPerLanguage[r.LanguageGroup]; !ok {
			add("%s: language_group %q tidak dikenal", where, r.LanguageGroup)
		}
		if r.GoldTranscript == "" {
			add("%s: gold_transcript kosong", where)
		}
		if r.Rater2Label != "" && !isClass(r.Rater2Label) {
			add("%s: rater2_label %q bukan salah satu dari lima kelas", where, r.Rater2Label)
		}
		if key := normalizePhrase(r.GoldTranscript); key != "" {
			if first, dup := seenPhrase[key]; dup {
				add("%s: gold_transcript identik dengan id=%q (aturan 6)", where, first)
			} else {
				seenPhrase[key] = r.ID
			}
		}
	}

	var noSpeaker, noAcoustic int
	for _, r := range d.Rows {
		if r.SpeakerID == "" {
			noSpeaker++
		}
		if r.AcousticCondition == "" {
			noAcoustic++
		}
	}
	if noSpeaker > 0 {
		add("speaker_id kosong pada %d baris (wajib terisi)", noSpeaker)
	}
	if noAcoustic > 0 {
		add("acoustic_condition kosong pada %d baris (wajib terisi)", noAcoustic)
	}

	// Composition rules 1-5.
	if len(d.Rows) != requiredRows {
		add("aturan 1: total %d baris, harus %d", len(d.Rows), requiredRows)
	}
	perClass := map[string]int{}
	perLang := map[string]int{}
	cell := map[string]int{} // language|class
	daruratHelp := 0
	for _, r := range d.Rows {
		perClass[r.GroundTruth]++
		perLang[r.LanguageGroup]++
		cell[r.LanguageGroup+"|"+r.GroundTruth]++
		if r.GroundTruth == "DARURAT" && helpKeyword.MatchString(r.GoldTranscript) {
			daruratHelp++
		}
	}
	for _, c := range Classes {
		if perClass[c] != requiredPerClass {
			add("aturan 2: kelas %s berisi %d frasa, harus %d", c, perClass[c], requiredPerClass)
		}
	}
	for _, g := range LanguageGroups {
		if perLang[g] != requiredPerLanguage[g] {
			add("aturan 3: kelompok %s berisi %d frasa, harus %d", g, perLang[g], requiredPerLanguage[g])
		}
	}
	for _, g := range LanguageGroups {
		for _, c := range Classes {
			if cell[g+"|"+c] == 0 {
				add("aturan 4: kelompok %s tidak punya frasa kelas %s", g, c)
			}
		}
	}
	if daruratHelp > maxDaruratHelpKeyword {
		add("aturan 5: %d frasa DARURAT mengandung tolong/tulung/help, maksimum %d", daruratHelp, maxDaruratHelpKeyword)
	}
	return v
}
