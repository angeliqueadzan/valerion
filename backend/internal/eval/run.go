package eval

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/angelique/valerion-backend/internal/service"
)

// Failure labels. A row whose classification failed gets one of these as its
// prediction: it is counted wrong for its ground-truth class and shows up as
// its own column in the confusion matrix — never hidden, never retold as a
// class.
const (
	LabelTimeout   = "__TIMEOUT__"
	LabelNetwork   = "__NETWORK__"
	LabelHTTP4xx   = "__HTTP_4xx__"
	LabelHTTP5xx   = "__HTTP_5xx__"
	LabelHTTPOther = "__HTTP_OTHER__"
	LabelMalformed = "__MALFORMED__"
	LabelOutOfEnum = "__OUT_OF_ENUM__"
	LabelError     = "__ERROR__" // not a ClassificationError (e.g. missing API key)
)

// Classifier is the one thing the harness needs from a classifier, so a run
// can use the production LLM, the keyword baseline, or a recorded fake.
type Classifier interface {
	// Classify returns the label and the raw model output (may be empty).
	Classify(ctx context.Context, transcript string) (label, rawResponse string, err error)
}

// Input kinds: which transcript column is classified. Running the same
// dataset once per kind is what separates STT-attributable errors from
// classifier-attributable ones.
const (
	InputGold = "gold"
	InputSTT  = "stt"
)

// RowResult is the outcome for one dataset row.
type RowResult struct {
	ID            string
	GroundTruth   string
	LanguageGroup string
	Prediction    string // a class or a failure label
	Correct       bool
	FailureClass  string // empty when a label was produced
	HTTPStatus    int
	RawResponse   string
	Attempts      int
	LatencyMS     int64 // last attempt only; per-row CSV, never in the JSON report
}

// RunConfig controls pacing and retries. Zero values mean "no pacing, no
// retries", which is what tests use.
type RunConfig struct {
	Input        string // InputGold or InputSTT
	Pacing       time.Duration
	MaxRetries   int
	RetryBackoff time.Duration
	Sleep        func(time.Duration) // defaults to time.Sleep
	Now          func() time.Time    // defaults to time.Now
}

// failureOf maps an error to its failure label.
func failureOf(err error) (label, class string, status int, raw string) {
	var ce *service.ClassificationError
	if !errors.As(err, &ce) {
		return LabelError, "error", 0, ""
	}
	switch ce.Class {
	case service.LLMFailureTimeout:
		label = LabelTimeout
	case service.LLMFailureNetwork:
		label = LabelNetwork
	case service.LLMFailureMalformed:
		label = LabelMalformed
	case service.LLMFailureOutOfEnum:
		label = LabelOutOfEnum
	case service.LLMFailureHTTPStatus:
		switch ce.HTTPStatus / 100 {
		case 4:
			label = LabelHTTP4xx
		case 5:
			label = LabelHTTP5xx
		default:
			label = LabelHTTPOther
		}
	default:
		label = LabelError
	}
	return label, string(ce.Class), ce.HTTPStatus, ce.RawResponse
}

// retryable reports whether a failure is infrastructure noise worth another
// attempt. Malformed and out-of-enum answers are the MODEL's behaviour: they
// are never retried, because retrying until the model behaves would erase
// exactly the failures the evaluation has to report.
func retryable(label string, status int) bool {
	switch label {
	case LabelTimeout, LabelNetwork, LabelHTTP5xx:
		return true
	case LabelHTTP4xx:
		return status == 429
	}
	return false
}

// Run classifies every row once (plus bounded retries for transient
// infrastructure failures) and returns one result per row, in dataset order.
func Run(ctx context.Context, c Classifier, rows []Row, cfg RunConfig) ([]RowResult, error) {
	sleep, now := cfg.Sleep, cfg.Now
	if sleep == nil {
		sleep = time.Sleep
	}
	if now == nil {
		now = time.Now
	}

	results := make([]RowResult, 0, len(rows))
	for i, row := range rows {
		transcript := row.GoldTranscript
		if cfg.Input == InputSTT {
			transcript = row.STTTranscript
		}
		if transcript == "" {
			return nil, fmt.Errorf("baris id=%q: transkrip %q kosong", row.ID, cfg.Input)
		}

		res := RowResult{ID: row.ID, GroundTruth: row.GroundTruth, LanguageGroup: row.LanguageGroup}
		for attempt := 0; ; attempt++ {
			if attempt > 0 {
				sleep(cfg.RetryBackoff)
			}
			start := now()
			label, raw, err := c.Classify(ctx, transcript)
			res.LatencyMS = now().Sub(start).Milliseconds()
			res.Attempts = attempt + 1

			if err == nil {
				res.Prediction, res.RawResponse = label, raw
				res.FailureClass, res.HTTPStatus = "", 0
				break
			}
			res.Prediction, res.FailureClass, res.HTTPStatus, res.RawResponse = failureOf(err)
			if attempt >= cfg.MaxRetries || !retryable(res.Prediction, res.HTTPStatus) {
				break
			}
		}
		res.Correct = res.Prediction == res.GroundTruth
		results = append(results, res)

		if i < len(rows)-1 && cfg.Pacing > 0 {
			sleep(cfg.Pacing)
		}
	}
	return results, nil
}
