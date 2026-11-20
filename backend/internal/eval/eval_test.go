package eval

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/angelique/valerion-backend/internal/service"
)

func near(a, b float64) bool { return math.Abs(a-b) < 1e-9 }

// pairsFromMatrix expands a confusion matrix into observations.
func pairsFromMatrix(m map[string]map[string]int) []Pair {
	var out []Pair
	for gt, row := range m {
		for pred, n := range row {
			for i := 0; i < n; i++ {
				out = append(out, Pair{gt, pred})
			}
		}
	}
	return out
}

// Hand-computed 5x5 case (K-08 §5). 20 rows per class.
//
//	            DAR OBAT BAN GEJ TID
//	DARURAT      18    0   0   2   0
//	OBAT          0   20   0   0   0
//	BANTUAN       1    0  17   0   2
//	GEJALA        3    0   0  16   1
//	TIDAK_DIKENAL 0    1   2   0  17
//
// trace = 88 -> ICA 0.88
// DARURAT : P = 18/22, R = 18/20 = 0.9, F1 = 2*18/(22+20) = 6/7
// OBAT    : P = 20/21, R = 1,           F1 = 40/41
// BANTUAN : P = 17/19, R = 17/20,       F1 = 34/39
// GEJALA  : P = 16/18, R = 16/20 = 0.8, F1 = 32/38
// TIDAK   : P = 17/20, R = 17/20,       F1 = 0.85
func TestCompute_HandComputedMatrix(t *testing.T) {
	matrix := map[string]map[string]int{
		"DARURAT":       {"DARURAT": 18, "GEJALA": 2},
		"OBAT":          {"OBAT": 20},
		"BANTUAN":       {"DARURAT": 1, "BANTUAN": 17, "TIDAK_DIKENAL": 2},
		"GEJALA":        {"DARURAT": 3, "GEJALA": 16, "TIDAK_DIKENAL": 1},
		"TIDAK_DIKENAL": {"OBAT": 1, "BANTUAN": 2, "TIDAK_DIKENAL": 17},
	}
	m := Compute(pairsFromMatrix(matrix))

	if m.N != 100 || !near(m.ICA, 0.88) {
		t.Fatalf("N=%d ICA=%v, want 100 / 0.88", m.N, m.ICA)
	}
	want := map[string]ClassMetrics{
		"DARURAT":       {18.0 / 22, 0.9, 6.0 / 7, 20},
		"OBAT":          {20.0 / 21, 1, 40.0 / 41, 20},
		"BANTUAN":       {17.0 / 19, 0.85, 34.0 / 39, 20},
		"GEJALA":        {16.0 / 18, 0.8, 32.0 / 38, 20},
		"TIDAK_DIKENAL": {0.85, 0.85, 0.85, 20},
	}
	var f1Sum float64
	for c, w := range want {
		g := m.PerClass[c]
		if !near(g.Precision, w.Precision) || !near(g.Recall, w.Recall) || !near(g.F1, w.F1) || g.Support != w.Support {
			t.Errorf("%s = %+v, want %+v", c, g, w)
		}
		f1Sum += w.F1
	}
	if !near(m.MacroF1, f1Sum/5) {
		t.Errorf("macro F1 = %v, want %v", m.MacroF1, f1Sum/5)
	}
	if m.Confusion["GEJALA"]["DARURAT"] != 3 {
		t.Errorf("confusion[GEJALA][DARURAT] = %d, want 3", m.Confusion["GEJALA"]["DARURAT"])
	}
}

// A failed row is a miss for its class and its own column — it must lower
// recall and must not vanish from the matrix.
func TestCompute_FailureLabelsCountAsMisses(t *testing.T) {
	pairs := []Pair{
		{"DARURAT", "DARURAT"}, {"DARURAT", "DARURAT"},
		{"DARURAT", LabelOutOfEnum}, {"DARURAT", LabelTimeout},
		{"OBAT", "OBAT"},
	}
	m := Compute(pairs)
	d := m.PerClass["DARURAT"]
	if d.Support != 4 || !near(d.Recall, 0.5) || !near(d.Precision, 1) {
		t.Fatalf("DARURAT = %+v, want support 4, recall 0.5, precision 1", d)
	}
	if !near(m.ICA, 0.6) {
		t.Fatalf("ICA = %v, want 0.6", m.ICA)
	}
	if m.Confusion["DARURAT"][LabelOutOfEnum] != 1 || m.Confusion["DARURAT"][LabelTimeout] != 1 {
		t.Fatalf("failure columns missing from confusion: %+v", m.Confusion["DARURAT"])
	}
}

func TestCompute_EmptyAndZeroDenominators(t *testing.T) {
	m := Compute(nil)
	if m.N != 0 || m.ICA != 0 || m.MacroF1 != 0 {
		t.Fatalf("empty input: %+v", m)
	}
	// A class that is never predicted and never present: all zeros, no NaN.
	m = Compute([]Pair{{"OBAT", "OBAT"}})
	if g := m.PerClass["GEJALA"]; g.Precision != 0 || g.Recall != 0 || g.F1 != 0 || g.Support != 0 {
		t.Fatalf("absent class = %+v", g)
	}
}

// Classic worked example: 2 raters, 50 items, yes/no.
// both yes 20, both no 15, A yes/B no 5, A no/B yes 10.
// po = 35/50 = 0.7; pe = (25/50)(30/50) + (25/50)(20/50) = 0.5; kappa = 0.4.
func TestCohenKappa(t *testing.T) {
	var a, b []string
	add := func(x, y string, n int) {
		for i := 0; i < n; i++ {
			a, b = append(a, x), append(b, y)
		}
	}
	add("yes", "yes", 20)
	add("no", "no", 15)
	add("yes", "no", 5)
	add("no", "yes", 10)

	k, ok := CohenKappa(a, b)
	if !ok || !near(k, 0.4) {
		t.Fatalf("kappa = %v ok=%v, want 0.4", k, ok)
	}
	if k, ok := CohenKappa([]string{"x", "y", "x"}, []string{"x", "y", "x"}); !ok || !near(k, 1) {
		t.Fatalf("perfect agreement: kappa=%v ok=%v", k, ok)
	}
	if _, ok := CohenKappa(nil, nil); ok {
		t.Fatal("empty input must be undefined")
	}
	if _, ok := CohenKappa([]string{"x"}, []string{"x", "y"}); ok {
		t.Fatal("length mismatch must be undefined")
	}
	if _, ok := CohenKappa([]string{"x", "x"}, []string{"x", "x"}); ok {
		t.Fatal("single label on both sides (pe = 1) must be undefined")
	}
}

// --- dataset -----------------------------------------------------------------

// validRows builds a synthetic dataset that satisfies every protocol rule.
// The "phrases" are opaque placeholders, not language: this tests the rule
// checker, and deliberately invents no Indonesian/Javanese/Sundanese text.
func validRows() []Row {
	// 34/33/33 across languages with exactly 20 per class.
	perLang := map[string][]int{ // counts per class, in Classes order
		"BI_BAKU":   {7, 7, 7, 7, 6},
		"JAWA_MIX":  {7, 7, 6, 6, 7},
		"SUNDA_MIX": {6, 6, 7, 7, 7},
	}
	var rows []Row
	for _, g := range LanguageGroups {
		for ci, c := range Classes {
			for i := 0; i < perLang[g][ci]; i++ {
				id := fmt.Sprintf("%s-%s-%02d", g, c, i)
				rows = append(rows, Row{
					ID: id, GroundTruth: c, LanguageGroup: g,
					GoldTranscript: "frasa " + id, SpeakerID: "S1", AcousticCondition: "quiet_30cm",
				})
			}
		}
	}
	return rows
}

func hasViolation(v []string, substr string) bool {
	for _, s := range v {
		if strings.Contains(s, substr) {
			return true
		}
	}
	return false
}

func TestValidate(t *testing.T) {
	if v := (&Dataset{Rows: validRows()}).Validate(); len(v) != 0 {
		t.Fatalf("a valid dataset was rejected: %v", v)
	}

	firstOf := func(rows []Row, class, lang string) int {
		for i, r := range rows {
			if r.GroundTruth == class && (lang == "" || r.LanguageGroup == lang) {
				return i
			}
		}
		t.Fatalf("no %s/%s row", class, lang)
		return -1
	}

	cases := []struct {
		name   string
		mutate func([]Row) []Row
		want   string
	}{
		{"99 rows", func(r []Row) []Row { return r[:99] }, "aturan 1"},
		{"class 19/21", func(r []Row) []Row {
			r[firstOf(r, "OBAT", "")].GroundTruth = "BANTUAN"
			return r
		}, "aturan 2: kelas OBAT berisi 19"},
		{"language 35/32", func(r []Row) []Row {
			r[firstOf(r, "OBAT", "JAWA_MIX")].LanguageGroup = "BI_BAKU"
			return r
		}, "aturan 3: kelompok BI_BAKU berisi 35"},
		{"a language group without one class", func(r []Row) []Row {
			for i := range r {
				if r[i].LanguageGroup == "SUNDA_MIX" && r[i].GroundTruth == "DARURAT" {
					r[i].LanguageGroup = "BI_BAKU"
				}
			}
			return r
		}, "aturan 4: kelompok SUNDA_MIX tidak punya frasa kelas DARURAT"},
		{"too many DARURAT help keywords", func(r []Row) []Row {
			n := 0
			for i := range r {
				if r[i].GroundTruth == "DARURAT" && n < 9 {
					r[i].GoldTranscript = fmt.Sprintf("Tolong %d", n)
					n++
				}
			}
			return r
		}, "aturan 5: 9 frasa DARURAT"},
		{"duplicate phrase (case/space-insensitive)", func(r []Row) []Row {
			r[1].GoldTranscript = "  " + strings.ToUpper(r[0].GoldTranscript) + " "
			return r
		}, "aturan 6"},
		{"duplicate id", func(r []Row) []Row { r[1].ID = r[0].ID; return r }, "id duplikat"},
		{"label outside the enum", func(r []Row) []Row { r[0].GroundTruth = "CHAT"; return r }, "bukan salah satu dari lima kelas"},
		{"unknown language group", func(r []Row) []Row { r[0].LanguageGroup = "BALI"; return r }, "language_group \"BALI\" tidak dikenal"},
		{"missing speaker", func(r []Row) []Row { r[0].SpeakerID = ""; return r }, "speaker_id kosong pada 1 baris"},
		{"missing acoustic condition", func(r []Row) []Row { r[0].AcousticCondition = ""; return r }, "acoustic_condition kosong"},
		{"invalid rater2 label", func(r []Row) []Row { r[0].Rater2Label = "maybe"; return r }, "rater2_label"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			v := (&Dataset{Rows: tc.mutate(validRows())}).Validate()
			if !hasViolation(v, tc.want) {
				t.Fatalf("expected a violation containing %q, got %v", tc.want, v)
			}
		})
	}

	t.Run("exactly 8 DARURAT help keywords is allowed", func(t *testing.T) {
		rows := validRows()
		n := 0
		for i := range rows {
			if rows[i].GroundTruth == "DARURAT" && n < 8 {
				rows[i].GoldTranscript = fmt.Sprintf("tulung %d", n)
				n++
			}
		}
		if v := (&Dataset{Rows: rows}).Validate(); len(v) != 0 {
			t.Fatalf("8 is the allowed maximum, got %v", v)
		}
	})
}

func writeTemp(t *testing.T, content string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "d.csv")
	if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestLoadDataset(t *testing.T) {
	t.Run("schema v2, columns located by name", func(t *testing.T) {
		p := writeTemp(t, "ground_truth,id,gold_transcript,language_group,stt_transcript,speaker_id,acoustic_condition,rater2_label,notes\n"+
			"OBAT,A01,\"satu, dua\",BI_BAKU,stt satu,S1,quiet_30cm,OBAT,catatan\n")
		ds, err := LoadDataset(p)
		if err != nil {
			t.Fatal(err)
		}
		want := Row{"A01", "OBAT", "BI_BAKU", "satu, dua", "stt satu", "S1", "quiet_30cm", "OBAT", "catatan"}
		if ds.Legacy || len(ds.Rows) != 1 || ds.Rows[0] != want {
			t.Fatalf("got %+v legacy=%v", ds.Rows, ds.Legacy)
		}
		if len(ds.SHA256) != 64 {
			t.Fatalf("sha256 = %q", ds.SHA256)
		}
	})

	t.Run("legacy header is readable with a warning and synthetic ids", func(t *testing.T) {
		p := writeTemp(t, "transcript,ground_truth,language_group\nx,OBAT,BI_BAKU\ny,GEJALA,JAWA_MIX\n")
		ds, err := LoadDataset(p)
		if err != nil {
			t.Fatal(err)
		}
		if !ds.Legacy || len(ds.Warnings) == 0 {
			t.Fatalf("legacy=%v warnings=%v", ds.Legacy, ds.Warnings)
		}
		if ds.Rows[0].ID != "R001" || ds.Rows[1].ID != "R002" || ds.Rows[0].GoldTranscript != "x" || ds.Rows[0].STTTranscript != "" {
			t.Fatalf("rows = %+v", ds.Rows)
		}
	})

	t.Run("same bytes -> same hash, changed bytes -> different hash", func(t *testing.T) {
		a, _ := LoadDataset(writeTemp(t, "transcript,ground_truth\nx,OBAT\n"))
		b, _ := LoadDataset(writeTemp(t, "transcript,ground_truth\nx,OBAT\n"))
		c, _ := LoadDataset(writeTemp(t, "transcript,ground_truth\nx,GEJALA\n"))
		if a.SHA256 != b.SHA256 || a.SHA256 == c.SHA256 {
			t.Fatalf("hashes: %s %s %s", a.SHA256, b.SHA256, c.SHA256)
		}
	})

	t.Run("no header -> error", func(t *testing.T) {
		if _, err := LoadDataset(writeTemp(t, "x,OBAT\n")); err == nil {
			t.Fatal("expected an error for a file without a header row")
		}
	})
}

// --- run + report ------------------------------------------------------------

// scriptedClassifier answers from a fixed script keyed by transcript; each
// key's answers are consumed in order (the last one repeats).
type scriptedClassifier struct {
	script map[string][]scripted
	calls  map[string]int
}

type scripted struct {
	label string
	raw   string
	err   error
}

func (s *scriptedClassifier) Classify(_ context.Context, transcript string) (string, string, error) {
	if s.calls == nil {
		s.calls = map[string]int{}
	}
	answers := s.script[transcript]
	i := s.calls[transcript]
	s.calls[transcript]++
	if i >= len(answers) {
		i = len(answers) - 1
	}
	a := answers[i]
	return a.label, a.raw, a.err
}

func fail(class service.LLMFailureClass, status int, raw string) error {
	return &service.ClassificationError{Class: class, HTTPStatus: status, RawResponse: raw}
}

func TestRun_FailuresAreLabelledAndOnlyTransientOnesRetried(t *testing.T) {
	rows := []Row{
		{ID: "1", GroundTruth: "DARURAT", LanguageGroup: "BI_BAKU", GoldTranscript: "ok"},
		{ID: "2", GroundTruth: "DARURAT", LanguageGroup: "BI_BAKU", GoldTranscript: "enum"},
		{ID: "3", GroundTruth: "OBAT", LanguageGroup: "JAWA_MIX", GoldTranscript: "malformed"},
		{ID: "4", GroundTruth: "OBAT", LanguageGroup: "JAWA_MIX", GoldTranscript: "timeout-then-ok"},
		{ID: "5", GroundTruth: "GEJALA", LanguageGroup: "SUNDA_MIX", GoldTranscript: "always-5xx"},
		{ID: "6", GroundTruth: "GEJALA", LanguageGroup: "SUNDA_MIX", GoldTranscript: "401"},
		{ID: "7", GroundTruth: "BANTUAN", LanguageGroup: "SUNDA_MIX", GoldTranscript: "429-then-ok"},
		{ID: "8", GroundTruth: "BANTUAN", LanguageGroup: "SUNDA_MIX", GoldTranscript: "wrong"},
	}
	c := &scriptedClassifier{script: map[string][]scripted{
		"ok":              {{label: "DARURAT", raw: `{"intent":"DARURAT"}`}},
		"enum":            {{err: fail(service.LLMFailureOutOfEnum, 0, `{"intent":"CHAT"}`)}},
		"malformed":       {{err: fail(service.LLMFailureMalformed, 0, "oops")}},
		"timeout-then-ok": {{err: fail(service.LLMFailureTimeout, 0, "")}, {label: "OBAT"}},
		"always-5xx":      {{err: fail(service.LLMFailureHTTPStatus, 503, "down")}},
		"401":             {{err: fail(service.LLMFailureHTTPStatus, 401, "no key")}},
		"429-then-ok":     {{err: fail(service.LLMFailureHTTPStatus, 429, "")}, {label: "BANTUAN"}},
		"wrong":           {{label: "DARURAT"}},
	}}
	var slept time.Duration
	results, err := Run(context.Background(), c, rows, RunConfig{
		Input: InputGold, MaxRetries: 2, RetryBackoff: time.Second,
		Sleep: func(d time.Duration) { slept += d },
	})
	if err != nil {
		t.Fatal(err)
	}

	type want struct {
		pred     string
		correct  bool
		attempts int
	}
	wants := []want{
		{"DARURAT", true, 1},
		{LabelOutOfEnum, false, 1}, // model failure: never retried
		{LabelMalformed, false, 1}, // model failure: never retried
		{"OBAT", true, 2},          // transient, recovered
		{LabelHTTP5xx, false, 3},   // transient, retries exhausted
		{LabelHTTP4xx, false, 1},   // 401 is not transient
		{"BANTUAN", true, 2},       // 429 is transient
		{"DARURAT", false, 1},      // plain misclassification
	}
	for i, w := range wants {
		g := results[i]
		if g.Prediction != w.pred || g.Correct != w.correct || g.Attempts != w.attempts {
			t.Errorf("row %s: pred=%s correct=%v attempts=%d, want %+v", g.ID, g.Prediction, g.Correct, g.Attempts, w)
		}
	}
	if results[1].RawResponse != `{"intent":"CHAT"}` || results[1].FailureClass != "out_of_enum" {
		t.Errorf("out-of-enum row lost its raw response/class: %+v", results[1])
	}
	if slept != 4*time.Second { // 1 + 2 + 1 retries, 1 s each
		t.Errorf("slept %s, want 4s of retry backoff", slept)
	}

	rep := BuildReport(RunMeta{Timestamp: "2026-11-16T00:00:00Z", Classifier: "llm", Input: InputGold},
		&Dataset{Rows: rows}, results)
	if len(rep.Failures) != 4 || len(rep.Misclassified) != 1 || rep.RetriedRows != 3 {
		t.Fatalf("failures=%d misclassified=%d retried=%d", len(rep.Failures), len(rep.Misclassified), rep.RetriedRows)
	}
	if rep.FailureCounts[LabelOutOfEnum] != 1 || rep.FailureCounts[LabelMalformed] != 1 ||
		rep.FailureCounts[LabelHTTP5xx] != 1 || rep.FailureCounts[LabelHTTP4xx] != 1 {
		t.Fatalf("failure counts = %+v", rep.FailureCounts)
	}
	if rep.Confusion["DARURAT"][LabelOutOfEnum] != 1 {
		t.Fatalf("out-of-enum not visible in confusion: %+v", rep.Confusion["DARURAT"])
	}
	if !near(rep.PerClass["DARURAT"].Recall, 0.5) {
		t.Fatalf("DARURAT recall = %v, want 0.5 (the failed row is a miss)", rep.PerClass["DARURAT"].Recall)
	}
	if rep.PerLanguage["SUNDA_MIX"].N != 4 || rep.PerLanguage["BI_BAKU"].N != 2 {
		t.Fatalf("per-language N wrong: %+v", rep.PerLanguage)
	}
	if rep.Overall.Kappa != nil || !strings.Contains(rep.Overall.KappaNote, "tidak ada rater kedua") {
		t.Fatalf("kappa must be null with a reason when there is no second rater: %+v", rep.Overall)
	}
}

func TestRun_STTInputUsesSTTColumnAndRefusesEmpty(t *testing.T) {
	c := &scriptedClassifier{script: map[string][]scripted{"dari stt": {{label: "OBAT"}}}}
	rows := []Row{{ID: "1", GroundTruth: "OBAT", GoldTranscript: "dari gold", STTTranscript: "dari stt"}}
	res, err := Run(context.Background(), c, rows, RunConfig{Input: InputSTT})
	if err != nil || !res[0].Correct || c.calls["dari stt"] != 1 {
		t.Fatalf("res=%+v err=%v calls=%v", res, err, c.calls)
	}
	rows[0].STTTranscript = ""
	if _, err := Run(context.Background(), c, rows, RunConfig{Input: InputSTT}); err == nil {
		t.Fatal("an empty stt_transcript must stop the run, not be classified as empty text")
	}
}

func TestBuildReport_Kappa(t *testing.T) {
	rows := []Row{
		{ID: "1", GroundTruth: "OBAT", Rater2Label: "OBAT"},
		{ID: "2", GroundTruth: "GEJALA", Rater2Label: "GEJALA"},
		{ID: "3", GroundTruth: "OBAT", Rater2Label: "GEJALA"},
		{ID: "4", GroundTruth: "GEJALA", Rater2Label: "GEJALA"},
	}
	meta := RunMeta{Timestamp: "2026-11-16T00:00:00Z"}

	// po = 3/4; pe = (2/4)(1/4) + (2/4)(3/4) = 0.5; kappa = 0.5.
	rep := BuildReport(meta, &Dataset{Rows: rows}, nil)
	if rep.Overall.Kappa == nil || !near(*rep.Overall.Kappa, 0.5) {
		t.Fatalf("kappa = %v, want 0.5", rep.Overall.Kappa)
	}

	rows[3].Rater2Label = ""
	rep = BuildReport(meta, &Dataset{Rows: rows}, nil)
	if rep.Overall.Kappa != nil || !strings.Contains(rep.Overall.KappaNote, "1 dari 4") {
		t.Fatalf("a partial second rating must give null: %+v", rep.Overall)
	}
}

// Two runs over the same recorded responses must produce byte-identical
// JSON once the timestamp is set equal (K-08 §5 determinism test).
func TestReport_DeterministicAndWritten(t *testing.T) {
	rows := validRows()
	runOnce := func(ts string) ([]byte, string, string) {
		script := map[string][]scripted{}
		for i, r := range rows {
			a := scripted{label: r.GroundTruth, raw: "raw-" + r.ID}
			switch i % 10 {
			case 3:
				a = scripted{label: "TIDAK_DIKENAL", raw: "raw-" + r.ID}
			case 7:
				a = scripted{err: fail(service.LLMFailureOutOfEnum, 0, "weird-"+r.ID)}
			}
			script[r.GoldTranscript] = []scripted{a}
		}
		tick := time.Unix(0, 0)
		res, err := Run(context.Background(), &scriptedClassifier{script: script}, rows, RunConfig{
			Input: InputGold,
			Now:   func() time.Time { tick = tick.Add(7 * time.Millisecond); return tick },
		})
		if err != nil {
			t.Fatal(err)
		}
		rep := BuildReport(RunMeta{Timestamp: ts, Classifier: "llm", Input: InputGold, Commit: "unknown"},
			&Dataset{Rows: rows}, res)
		jsonPath, csvPath, err := WriteReport(t.TempDir(), rep, res)
		if err != nil {
			t.Fatal(err)
		}
		body, err := os.ReadFile(jsonPath)
		if err != nil {
			t.Fatal(err)
		}
		return body, jsonPath, csvPath
	}

	a, jsonPath, csvPath := runOnce("2026-11-16T03:14:00Z")
	b, _, _ := runOnce("2026-11-16T03:14:00Z")
	if string(a) != string(b) {
		t.Fatal("two runs over identical responses produced different JSON")
	}
	if filepath.Base(jsonPath) != "20261116T031400Z_llm_gold_run.json" {
		t.Fatalf("unexpected report name %s", filepath.Base(jsonPath))
	}

	// Every field the protocol promises is present.
	var decoded map[string]json.RawMessage
	if err := json.Unmarshal(a, &decoded); err != nil {
		t.Fatal(err)
	}
	for _, key := range []string{"run", "overall", "per_class", "per_language", "confusion", "failure_counts", "failures", "misclassified"} {
		if _, ok := decoded[key]; !ok {
			t.Errorf("report is missing %q", key)
		}
	}
	var run map[string]any
	_ = json.Unmarshal(decoded["run"], &run)
	for _, key := range []string{"timestamp", "commit", "classifier", "input", "model_id", "temperature", "thinking_level",
		"prompt_version", "prompt_sha256", "dataset_sha256", "dataset_rows", "stt_engine", "speaker_id", "acoustic_condition"} {
		if _, ok := run[key]; !ok {
			t.Errorf("run metadata is missing %q", key)
		}
	}
	if !strings.Contains(string(a), `"kappa": null`) {
		t.Error(`report must carry "kappa": null when there is no second rater`)
	}

	// The per-row CSV has one line per row plus the header, raw responses
	// included, and no transcript column.
	rowsCSV, err := os.ReadFile(csvPath)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(string(rowsCSV)), "\n")
	if len(lines) != len(rows)+1 {
		t.Fatalf("rows csv has %d lines, want %d", len(lines), len(rows)+1)
	}
	if strings.Contains(lines[0], "transcript") || !strings.Contains(lines[0], "raw_response") {
		t.Fatalf("unexpected rows csv header: %s", lines[0])
	}
	if !strings.Contains(string(rowsCSV), "weird-") {
		t.Fatal("raw response of a failed row is not in the rows csv")
	}
}
