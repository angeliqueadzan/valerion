package eval

// Pair is one (ground truth, prediction) observation. Prediction is either a
// class or a failure label (see run.go); a failure label is never a class,
// so it always counts as a miss for the ground-truth class.
type Pair struct {
	GroundTruth string
	Prediction  string
}

// ClassMetrics are the per-class scores. Support is the number of rows whose
// ground truth is this class. A ratio with a zero denominator is reported as
// 0 (JSON has no NaN); Support tells the reader when that happened.
type ClassMetrics struct {
	Precision float64 `json:"precision"`
	Recall    float64 `json:"recall"`
	F1        float64 `json:"f1"`
	Support   int     `json:"support"`
}

// Metrics is one full metric block — computed once pooled and once per
// language group, with identical code.
type Metrics struct {
	N        int                     `json:"n"`
	ICA      float64                 `json:"ica"`
	MacroF1  float64                 `json:"macro_f1"`
	PerClass map[string]ClassMetrics `json:"per_class"`
	// Confusion[groundTruth][prediction]. Rows are the five classes; columns
	// are the five classes plus any failure label that occurred.
	Confusion map[string]map[string]int `json:"confusion"`
}

// Compute derives every metric from the confusion matrix:
//
//	precision(c) = TP / (TP + FP)
//	recall(c)    = TP / (TP + FN)
//	f1(c)        = 2PR / (P + R)
//	ICA          = trace / total
//	macro F1     = mean of f1(c) over the five classes
//
// O(n) time, O(k^2) space for k labels.
func Compute(pairs []Pair) Metrics {
	m := Metrics{
		N:         len(pairs),
		PerClass:  map[string]ClassMetrics{},
		Confusion: map[string]map[string]int{},
	}
	for _, gt := range Classes {
		m.Confusion[gt] = map[string]int{}
		for _, p := range Classes {
			m.Confusion[gt][p] = 0
		}
	}

	correct := 0
	predicted := map[string]int{} // column totals
	for _, p := range pairs {
		if m.Confusion[p.GroundTruth] == nil {
			m.Confusion[p.GroundTruth] = map[string]int{}
		}
		m.Confusion[p.GroundTruth][p.Prediction]++
		predicted[p.Prediction]++
		if p.GroundTruth == p.Prediction {
			correct++
		}
	}
	if m.N > 0 {
		m.ICA = float64(correct) / float64(m.N)
	}

	var f1Sum float64
	for _, c := range Classes {
		tp := m.Confusion[c][c]
		support := 0
		for _, n := range m.Confusion[c] {
			support += n
		}
		cm := ClassMetrics{Support: support}
		if predicted[c] > 0 {
			cm.Precision = float64(tp) / float64(predicted[c])
		}
		if support > 0 {
			cm.Recall = float64(tp) / float64(support)
		}
		if cm.Precision+cm.Recall > 0 {
			cm.F1 = 2 * cm.Precision * cm.Recall / (cm.Precision + cm.Recall)
		}
		m.PerClass[c] = cm
		f1Sum += cm.F1
	}
	m.MacroF1 = f1Sum / float64(len(Classes))
	return m
}

// CohenKappa is the agreement between two label sequences corrected for
// chance: kappa = (po - pe) / (1 - pe). ok is false when it is undefined
// (no observations, different lengths, or pe == 1).
//
// In this harness it is ONLY ever applied to two human raters
// (ground_truth vs rater2_label). It is deliberately not applied to
// ground truth vs model output: those are two different quantities and the
// thesis must not mix them.
func CohenKappa(a, b []string) (kappa float64, ok bool) {
	n := len(a)
	if n == 0 || n != len(b) {
		return 0, false
	}
	countA := map[string]int{}
	countB := map[string]int{}
	agree := 0
	for i := range a {
		countA[a[i]]++
		countB[b[i]]++
		if a[i] == b[i] {
			agree++
		}
	}
	po := float64(agree) / float64(n)
	var pe float64
	for label, ca := range countA {
		pe += float64(ca) / float64(n) * float64(countB[label]) / float64(n)
	}
	if pe >= 1 {
		return 0, false
	}
	return (po - pe) / (1 - pe), true
}
