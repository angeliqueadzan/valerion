package service

import (
	"bytes"
	"context"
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

const openRouterSystemPrompt = `Anda adalah classifier suara Vale untuk aplikasi Valerion untuk lansia penderita penyakit jantung.

Tugas Anda: Klasifikasikan input suara pengguna ke dalam salah satu dari LIMA kelas berikut:

GEJALA — Pengguna melaporkan ketidaknyamanan fisik secara tenang — pusing ringan, mual, lemas, tidak enak badan — di mana pengguna masih jelas dalam kendali penuh dan berbicara dengan tenang. Gunakan kelas ini HANYA ketika nada ucapan dan kata-kata yang digunakan menunjukkan pelaporan kondisi, bukan seruan minta tolong.

DARURAT — Pengguna dalam kondisi darurat fisik — sudah jatuh, nyeri dada hebat, tidak bisa bergerak, kehilangan kesadaran, kondisi mengancam jiwa SEKARANG, atau menggunakan kata-kata seruan minta tolong seperti "tolong", "tulung", "help". Termasuk ekspresi dalam Bahasa Sunda ("teu damang", "sirahku mumet") atau Jawa ("mosok saya nggih", "mboten sae") saat digunakan sebagai seruan darurat. Saat ragu antara GEJALA dan DARURAT, SELALU pilih DARURAT. Biaya false negative pada DARURAT jauh lebih besar dari false positive.

OBAT — pengguna melaporkan minum obat, menanyakan jadwal obat, atau menanyakan tentang obat yang harus diminum.

BANTUAN — pengguna meminta bantuan untuk menelepon keluarga, Guardian, atau bantuan umum selain darurat.

TIDAK_DIKENAL — input tidak cocok dengan kelas di atas sama sekali.

Pengguna mungkin menggunakan campuran Bahasa Indonesia, Sunda, dan Jawa. Toleransi code-mixing tersebut.

Return HANYA JSON murni tanpa markdown wrapper, tanpa teks lain apapun.
Format: {"intent": "DARURAT"}`

// PatientContext carries the HW profile fields the classifier may use as
// background: age + primary diagnosis only — no name (privacy minimal).
// Nil-able throughout: a nil context, or nil/empty fields, yields the
// static base prompt byte-for-byte, so callers without profile data
// behave exactly as before.
type PatientContext struct {
	Age       *int
	Diagnosis *string
}

// buildSystemPrompt appends the patient context block to the locked base
// prompt. The base text above is never modified — only the suffix is new.
func buildSystemPrompt(base string, pc *PatientContext) string {
	if pc == nil {
		return base
	}
	var b strings.Builder
	b.WriteString(base)
	wrote := false
	if pc.Age != nil {
		fmt.Fprintf(&b, "\n\nKonteks pasien — usia: %d tahun.", *pc.Age)
		wrote = true
	}
	if pc.Diagnosis != nil && *pc.Diagnosis != "" {
		if !wrote {
			b.WriteString("\n\nKonteks pasien.")
		}
		fmt.Fprintf(&b, " Diagnosis utama: %s.", *pc.Diagnosis)
		wrote = true
	}
	if wrote {
		b.WriteString(" Gunakan konteks ini hanya sebagai latar; bila ragu antara GEJALA dan DARURAT, tetap pilih DARURAT.")
	}
	return b.String()
}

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

func (s *OpenRouterLLMService) ClassifyIntent(ctx context.Context, userText string, pc *PatientContext) (*IntentResult, error) {
	if s.apiKey == "" {
		return nil, fmt.Errorf("OpenRouter API key not configured")
	}

	reqBody := openRouterRequest{
		Model: s.model,
		Messages: []openRouterMessage{
			{Role: "system", Content: buildSystemPrompt(openRouterSystemPrompt, pc)},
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

	resp, err := s.httpClient.Do(httpReq)
	if err != nil {
		return nil, fmt.Errorf("openrouter request failed: %w", err)
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, fmt.Errorf("read openrouter response: %w", err)
	}

	var parsed openRouterResponse
	if err := json.Unmarshal(body, &parsed); err != nil {
		return nil, fmt.Errorf("parse openrouter response: %w", err)
	}

	if resp.StatusCode != http.StatusOK {
		msg := string(body)
		if parsed.Error != nil {
			msg = parsed.Error.Message
		}
		return nil, fmt.Errorf("openrouter returned status %d: %s", resp.StatusCode, msg)
	}

	if len(parsed.Choices) == 0 {
		return nil, fmt.Errorf("empty openrouter response")
	}

	text := strings.TrimSpace(parsed.Choices[0].Message.Content)
	if text == "" {
		return nil, fmt.Errorf("empty openrouter completion text")
	}

	var result IntentResult
	if err := json.Unmarshal([]byte(text), &result); err != nil {
		return nil, fmt.Errorf("parse intent JSON: %w", err)
	}

	log.Printf("[Vale Voice] OpenRouter model=%s raw response: %s", s.model, text)
	return &result, nil
}
