package service

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// TestLLMDeterminismLock pins the classifier parameters the Bab 4
// experiments were run with. If this test fails, someone changed the
// request shape — re-run the eval before trusting old numbers.
func TestLLMDeterminismLock(t *testing.T) {
	var got map[string]interface{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		if err := json.Unmarshal(body, &got); err != nil {
			t.Fatalf("request is not JSON: %v", err)
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"{\"intent\":\"DARURAT\"}"}}]}`))
	}))
	defer srv.Close()

	svc := NewOpenRouterLLMService("test-key", srv.URL, "test-model")
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	res, err := svc.ClassifyIntent(ctx, "tolong saya jatuh", nil)
	if err != nil {
		t.Fatalf("ClassifyIntent: %v", err)
	}
	if res.Intent != "DARURAT" {
		t.Fatalf("intent = %q, want DARURAT", res.Intent)
	}

	if got["temperature"] != float64(0) {
		t.Fatalf("temperature = %v, want 0", got["temperature"])
	}
	if got["max_tokens"] != float64(64) {
		t.Fatalf("max_tokens = %v, want 64", got["max_tokens"])
	}
	rf, _ := got["response_format"].(map[string]interface{})
	if rf["type"] != "json_schema" {
		t.Fatalf("response_format.type = %v, want json_schema", rf["type"])
	}
	schema, _ := rf["json_schema"].(map[string]interface{})
	if schema["strict"] != true {
		t.Fatalf("json_schema.strict = %v, want true", schema["strict"])
	}
	def, _ := schema["schema"].(map[string]interface{})
	props, _ := def["properties"].(map[string]interface{})
	intent, _ := props["intent"].(map[string]interface{})
	enum, _ := intent["enum"].([]interface{})
	if len(enum) != 5 {
		t.Fatalf("intent enum has %d values, want 5", len(enum))
	}
	reasoning, _ := got["reasoning"].(map[string]interface{})
	if reasoning["enabled"] != false {
		t.Fatalf("reasoning.enabled = %v, want false", reasoning["enabled"])
	}
}

// TestBuildSystemPrompt pins the patient-context injection: nil context
// reproduces the static prompt byte-for-byte; set fields appear verbatim;
// absent fields leave no half-written lines.
func TestBuildSystemPrompt(t *testing.T) {
	if got := buildSystemPrompt(openRouterSystemPrompt, nil); got != openRouterSystemPrompt {
		t.Fatal("nil context must reproduce the base prompt exactly")
	}

	age := 68
	diag := "Gagal Jantung"
	got := buildSystemPrompt(openRouterSystemPrompt, &PatientContext{Age: &age, Diagnosis: &diag})
	if !strings.Contains(got, "usia: 68 tahun") {
		t.Fatalf("missing age line in %q", got)
	}
	if !strings.Contains(got, "Diagnosis utama: Gagal Jantung.") {
		t.Fatalf("missing diagnosis line in %q", got)
	}
	if !strings.HasPrefix(got, openRouterSystemPrompt) {
		t.Fatal("base prompt must stay verbatim as prefix")
	}

	onlyAge := buildSystemPrompt(openRouterSystemPrompt, &PatientContext{Age: &age})
	if strings.Contains(onlyAge, "Diagnosis utama") {
		t.Fatalf("no diagnosis line expected in %q", onlyAge)
	}

	empty := buildSystemPrompt(openRouterSystemPrompt, &PatientContext{})
	if empty != openRouterSystemPrompt {
		t.Fatal("empty context must reproduce the base prompt exactly")
	}

	blankDiag := ""
	blank := buildSystemPrompt(openRouterSystemPrompt, &PatientContext{Diagnosis: &blankDiag})
	if blank != openRouterSystemPrompt {
		t.Fatal("blank diagnosis must reproduce the base prompt exactly")
	}
}
