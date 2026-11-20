package service

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"strings"
	"time"
)

type IntentResult struct {
	Intent string `json:"intent"`
	// RawResponse is the model's completion text exactly as returned, kept
	// for analysis. Not part of the model's JSON, hence `json:"-"`.
	RawResponse string `json:"-"`
}

// Locked classifier parameters for the Bab 4 experiments: the eval
// numbers only mean something while these stay fixed. Changing any of
// them invalidates already-run experiments — and fails
// TestLLMDeterminismLock. Strict schema + disabled reasoning are asserted
// on the request payload in that test (structural, not constants).
const (
	llmTemperature = 0
	llmMaxTokens   = 64
)

// OpenRouterLLMService calls the Vale Voice classifier model through
// OpenRouter's OpenAI-compatible Chat Completions API. Model, temperature,
// and response schema are fixed per AGENTS.md <llm-config> — do not change
// without explicit instruction, it invalidates Bab 4 experiments already run.
type OpenRouterLLMService struct {
	apiKey     string
	baseURL    string
	model      string
	httpClient *http.Client
}

// openRouterSystemPrompt and PromptVersion live in vale_voice_prompt.go —
// the prompt is a versioned experimental artifact and gets its own file.

// The system prompt is sent verbatim, with nothing appended per patient
// (decision 2026-11-12). Production must run the exact prompt the Bab 4
// harness evaluates, otherwise the reported metrics describe a different
// system; and no patient health data (age, diagnosis) leaves the backend
// for the third-party LLM. TestLLMDeterminismLock asserts this.

func NewOpenRouterLLMService(apiKey, baseURL, model string) *OpenRouterLLMService {
	if baseURL == "" {
		baseURL = "https://openrouter.ai/api/v1"
	}
	if model == "" {
		model = "google/gemini-3.1-flash-lite"
	}
	return &OpenRouterLLMService{
		apiKey:     apiKey,
		baseURL:    strings.TrimRight(baseURL, "/"),
		model:      model,
		httpClient: &http.Client{Timeout: 10 * time.Second},
	}
}

type openRouterRequest struct {
	Model          string               `json:"model"`
	Messages       []openRouterMessage  `json:"messages"`
	Temperature    float64              `json:"temperature"`
	MaxTokens      int                  `json:"max_tokens"`
	ResponseFormat openRouterRespFormat `json:"response_format"`
	Reasoning      openRouterReasoning  `json:"reasoning"`
}

type openRouterMessage struct {
	Role    string `json:"role"`
	Content string `json:"content"`
}

type openRouterRespFormat struct {
	Type       string             `json:"type"`
	JSONSchema openRouterJSONSpec `json:"json_schema"`
}

type openRouterJSONSpec struct {
	Name   string                 `json:"name"`
	Strict bool                   `json:"strict"`
	Schema map[string]interface{} `json:"schema"`
}

// Reasoning is turned off — Gemini's "minimal" thinking level has no direct
// equivalent in OpenRouter's unified reasoning param, and a 5-way keyword
// classification does not need reasoning tokens.
type openRouterReasoning struct {
	Enabled bool `json:"enabled"`
}

type openRouterResponse struct {
	Choices []struct {
		Message struct {
			Content string `json:"content"`
		} `json:"message"`
	} `json:"choices"`
	Error *struct {
		Message string `json:"message"`
	} `json:"error"`
}

func (s *OpenRouterLLMService) ClassifyIntent(ctx context.Context, userText string) (*IntentResult, error) {
	if s.apiKey == "" {
		return nil, fmt.Errorf("OpenRouter API key not configured")
	}

	reqBody := openRouterRequest{
		Model: s.model,
		Messages: []openRouterMessage{
			{Role: "system", Content: openRouterSystemPrompt},
			{Role: "user", Content: userText},
		},
		Temperature: llmTemperature,
		MaxTokens:   llmMaxTokens,
		ResponseFormat: openRouterRespFormat{
			Type: "json_schema",
			JSONSchema: openRouterJSONSpec{
				Name:   "intent_classification",
				Strict: true,
				Schema: map[string]interface{}{
					"type": "object",
					"properties": map[string]interface{}{
						"intent": map[string]interface{}{
							"type": "string",
							"enum": []string{"DARURAT", "OBAT", "BANTUAN", "TIDAK_DIKENAL", "GEJALA"},
						},
					},
					"required":             []string{"intent"},
					"additionalProperties": false,
				},
			},
		},
		Reasoning: openRouterReasoning{Enabled: false},
	}

	payload, err := json.Marshal(reqBody)
	if err != nil {
		return nil, fmt.Errorf("marshal openrouter request: %w", err)
	}

	httpReq, err := http.NewRequestWithContext(ctx, http.MethodPost, s.baseURL+"/chat/completions", bytes.NewReader(payload))
	if err != nil {
		return nil, fmt.Errorf("build openrouter request: %w", err)
	}
	httpReq.Header.Set("Content-Type", "application/json")
	httpReq.Header.Set("Authorization", "Bearer "+s.apiKey)

	// From here on every failure is a *ClassificationError with exactly one
	// class — timeout, network, non-200, malformed, out-of-enum — so each is
	// a distinct, countable outcome (AGENTS.md §3.3 item 5).
	resp, err := s.httpClient.Do(httpReq)
	if err != nil {
		return nil, s.fail(classifyTransportError(err))
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, s.fail(classifyTransportError(err))
	}

	// Status first: an error page is usually not JSON, and must be counted
	// as "non-200", not as "malformed".
	if resp.StatusCode != http.StatusOK {
		return nil, s.fail(&ClassificationError{
			Class:       LLMFailureHTTPStatus,
			HTTPStatus:  resp.StatusCode,
			RawResponse: truncateRaw(body),
		})
	}

	var parsed openRouterResponse
	if err := json.Unmarshal(body, &parsed); err != nil {
		return nil, s.fail(&ClassificationError{
			Class: LLMFailureMalformed, RawResponse: truncateRaw(body), Detail: "response body is not JSON",
		})
	}
	if len(parsed.Choices) == 0 {
		return nil, s.fail(&ClassificationError{
			Class: LLMFailureMalformed, RawResponse: truncateRaw(body), Detail: "no choices",
		})
	}

	text := strings.TrimSpace(parsed.Choices[0].Message.Content)
	if text == "" {
		return nil, s.fail(&ClassificationError{
			Class: LLMFailureMalformed, RawResponse: truncateRaw(body), Detail: "empty completion",
		})
	}

	var result IntentResult
	if err := json.Unmarshal([]byte(text), &result); err != nil {
		return nil, s.fail(&ClassificationError{
			Class: LLMFailureMalformed, RawResponse: truncateRaw([]byte(text)), Detail: "completion is not JSON",
		})
	}

	// Strict parse: anything outside the five labels (including a missing
	// intent) is a classification FAILURE, never coerced to a label.
	if !validIntents[result.Intent] {
		return nil, s.fail(&ClassificationError{
			Class: LLMFailureOutOfEnum, RawResponse: truncateRaw([]byte(text)),
		})
	}
	result.RawResponse = text

	// Prompt version is logged with every classification (AGENTS.md §3.3
	// item 2) so any stored raw response is attributable to a prompt
	// version without guesswork.
	log.Printf("[Vale Voice] OpenRouter model=%s prompt_version=%s raw response: %s", s.model, PromptVersion, text)
	return &result, nil
}

// fail logs one classification failure by class and returns it. The raw
// response is deliberately NOT logged — an unexpected answer could echo the
// user's transcript; only its length is. Callers that need the text (the
// eval harness) read ClassificationError.RawResponse.
func (s *OpenRouterLLMService) fail(e *ClassificationError) error {
	log.Printf("[Vale Voice] classification failure class=%s status=%d model=%s prompt_version=%s raw_len=%d",
		e.Class, e.HTTPStatus, s.model, PromptVersion, len(e.RawResponse))
	return e
}

// ClassifierParams is everything about the classifier that affects a result,
// read from the values actually sent on the wire. The eval harness writes it
// into each run's metadata (AGENTS.md §6) instead of retyping constants.
type ClassifierParams struct {
	ModelID          string
	Temperature      float64
	MaxTokens        int
	ReasoningEnabled bool
	PromptVersion    string
	PromptSHA256     string
}

func (s *OpenRouterLLMService) Params() ClassifierParams {
	sum := sha256.Sum256([]byte(openRouterSystemPrompt))
	return ClassifierParams{
		ModelID:          s.model,
		Temperature:      llmTemperature,
		MaxTokens:        llmMaxTokens,
		ReasoningEnabled: false, // matches openRouterReasoning{Enabled: false} above
		PromptVersion:    PromptVersion,
		PromptSHA256:     hex.EncodeToString(sum[:]),
	}
}
