package service

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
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

	res, err := svc.ClassifyIntent(ctx, "tolong saya jatuh")
	if err != nil {
		t.Fatalf("ClassifyIntent: %v", err)
	}
	if res.Intent != "DARURAT" {
		t.Fatalf("intent = %q, want DARURAT", res.Intent)
	}

	// The system message on the wire must be the pinned prompt, byte for
	// byte: production and the Bab 4 harness share this one code path, so
	// anything appended here (e.g. per-patient context) would make the
	// reported metrics describe a different system than the deployed one.
	msgs, _ := got["messages"].([]interface{})
	if len(msgs) != 2 {
		t.Fatalf("messages has %d entries, want 2 (system, user)", len(msgs))
	}
	sys, _ := msgs[0].(map[string]interface{})
	if sys["role"] != "system" || sys["content"] != openRouterSystemPrompt {
		t.Fatal("system message differs from the pinned openRouterSystemPrompt")
	}
	usr, _ := msgs[1].(map[string]interface{})
	if usr["role"] != "user" || usr["content"] != "tolong saya jatuh" {
		t.Fatalf("user message = %v, want the raw transcript", usr)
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

// TestPromptVersionPinnedHash pins the exact bytes of the v1 prompt — the
// text that produced the 2026-10-29 eval runs (96.00% / 97.00% ICA). Any
// edit to openRouterSystemPrompt changes its SHA-256 and fails here;
// that is deliberate (AGENTS.md §3.3 item 2): a prompt change is an
// experimental-variable change. In the same change as the edit, bump
// PromptVersion in vale_voice_prompt.go and update the pinned hash below,
// and record the change in reports-history/.
func TestPromptVersionPinnedHash(t *testing.T) {
	const v1PromptSHA256 = "ae9df79efb99cb2041f2fa1d7e70e19124da99d1e6c61e820999e6a883268fe1"
	if PromptVersion == "" {
		t.Fatal("PromptVersion must not be empty")
	}
	sum := sha256.Sum256([]byte(openRouterSystemPrompt))
	got := hex.EncodeToString(sum[:])
	if got != v1PromptSHA256 {
		t.Fatalf("prompt text differs from the pinned %s version (sha256 %s). If the change is intended: bump PromptVersion in vale_voice_prompt.go, update v1PromptSHA256, and record the change in reports-history/. If not: revert the prompt text.", PromptVersion, got)
	}
}
