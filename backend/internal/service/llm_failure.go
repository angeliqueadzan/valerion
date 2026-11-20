package service

import (
	"context"
	"errors"
	"fmt"
	"net"
)

// LLMFailureClass names why a classification produced no usable label. Each
// class is a distinct, logged outcome (AGENTS.md 3.3 item 5) so the error
// rate can be reported per class instead of as one opaque "LLM error".
type LLMFailureClass string

const (
	// The request did not complete within the HTTP client / context deadline.
	LLMFailureTimeout LLMFailureClass = "timeout"
	// Transport failure that is not a timeout (DNS, refused, reset).
	LLMFailureNetwork LLMFailureClass = "network"
	// OpenRouter answered with a non-200 status.
	LLMFailureHTTPStatus LLMFailureClass = "http_status"
	// 200, but the body is not the expected JSON / carries no completion.
	LLMFailureMalformed LLMFailureClass = "malformed"
	// Well-formed JSON whose intent is not one of the five labels.
	LLMFailureOutOfEnum LLMFailureClass = "out_of_enum"
)

// Sentinels for errors.Is. Every ClassificationError wraps exactly one.
var (
	ErrLLMTimeout     = errors.New("llm: timeout")
	ErrLLMNetwork     = errors.New("llm: network error")
	ErrLLMHTTPStatus  = errors.New("llm: non-200 response")
	ErrLLMMalformed   = errors.New("llm: malformed response")
	ErrOutOfEnumLabel = errors.New("label di luar enum lima kelas")
)

var llmFailureSentinel = map[LLMFailureClass]error{
	LLMFailureTimeout:    ErrLLMTimeout,
	LLMFailureNetwork:    ErrLLMNetwork,
	LLMFailureHTTPStatus: ErrLLMHTTPStatus,
	LLMFailureMalformed:  ErrLLMMalformed,
	LLMFailureOutOfEnum:  ErrOutOfEnumLabel,
}

// ClassificationError is a classification that yielded NO label. It is never
// turned into a label: an out-of-enum or unreadable answer is a failure of
// the classifier, and coercing it to TIDAK_DIKENAL would hide that failure
// inside a legitimate class and corrupt the confusion matrix.
type ClassificationError struct {
	Class      LLMFailureClass
	HTTPStatus int // set for LLMFailureHTTPStatus only
	// RawResponse is what the model/provider actually returned, kept for
	// analysis (the eval harness stores it per row). May be empty.
	RawResponse string
	Detail      string
}

func (e *ClassificationError) Error() string {
	msg := fmt.Sprintf("classification failed (%s)", e.Class)
	if e.HTTPStatus != 0 {
		msg += fmt.Sprintf(" status=%d", e.HTTPStatus)
	}
	if e.Detail != "" {
		msg += ": " + e.Detail
	}
	return msg
}

// Unwrap exposes the class sentinel, so callers can use errors.Is.
func (e *ClassificationError) Unwrap() error { return llmFailureSentinel[e.Class] }

// classifyTransportError separates a timeout from every other transport
// failure. Both keep the cause's text as Detail; neither has a raw response.
func classifyTransportError(err error) *ClassificationError {
	class := LLMFailureNetwork
	var netErr net.Error
	if errors.Is(err, context.DeadlineExceeded) || (errors.As(err, &netErr) && netErr.Timeout()) {
		class = LLMFailureTimeout
	}
	return &ClassificationError{Class: class, Detail: err.Error()}
}

// maxRawResponseKept bounds how much of an unexpected body is retained, so a
// large HTML error page cannot bloat logs or result files.
const maxRawResponseKept = 2048

func truncateRaw(b []byte) string {
	if len(b) > maxRawResponseKept {
		return string(b[:maxRawResponseKept])
	}
	return string(b)
}

// validIntents is the closed output space of the classifier. It mirrors the
// enum in the request's JSON schema; keeping the check here as well means a
// provider that ignores `strict` still cannot smuggle a sixth label in.
var validIntents = map[string]bool{
	"DARURAT": true, "OBAT": true, "BANTUAN": true, "TIDAK_DIKENAL": true, "GEJALA": true,
}
