package service

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

// Each way the classifier can fail must surface as its own class, and an
// out-of-enum answer must never come back as a label (K-08).
func TestClassifyIntent_FailureClasses(t *testing.T) {
	completion := func(content string) string {
		return `{"choices":[{"message":{"content":` + content + `}}]}`
	}
	cases := []struct {
		name     string
		status   int
		body     string
		delay    time.Duration
		want     error
		wantCode int
	}{
		{"non-200 with HTML body is http_status, not malformed", 503, "<html>down</html>", 0, ErrLLMHTTPStatus, 503},
		{"rate limited", 429, `{"error":{"message":"slow down"}}`, 0, ErrLLMHTTPStatus, 429},
		{"200 body not JSON", 200, "not json", 0, ErrLLMMalformed, 0},
		{"200 no choices", 200, `{"choices":[]}`, 0, ErrLLMMalformed, 0},
		{"200 empty completion", 200, completion(`""`), 0, ErrLLMMalformed, 0},
		{"200 completion not JSON", 200, completion(`"DARURAT"`), 0, ErrLLMMalformed, 0},
		{"sixth label", 200, completion(`"{\"intent\":\"CHAT\"}"`), 0, ErrOutOfEnumLabel, 0},
		{"lowercase label is not the enum", 200, completion(`"{\"intent\":\"darurat\"}"`), 0, ErrOutOfEnumLabel, 0},
		{"missing intent", 200, completion(`"{}"`), 0, ErrOutOfEnumLabel, 0},
		{"timeout", 200, completion(`"{\"intent\":\"OBAT\"}"`), 300 * time.Millisecond, ErrLLMTimeout, 0},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				time.Sleep(tc.delay)
				w.WriteHeader(tc.status)
				_, _ = w.Write([]byte(tc.body))
			}))
			defer srv.Close()

			svc := NewOpenRouterLLMService("k", srv.URL, "m")
			svc.httpClient.Timeout = 100 * time.Millisecond

			res, err := svc.ClassifyIntent(context.Background(), "x")
			if res != nil {
				t.Fatalf("a failure returned a result: %+v", res)
			}
			if !errors.Is(err, tc.want) {
				t.Fatalf("got %v, want %v", err, tc.want)
			}
			var ce *ClassificationError
			if !errors.As(err, &ce) {
				t.Fatalf("error is not a *ClassificationError: %T", err)
			}
			if ce.HTTPStatus != tc.wantCode {
				t.Fatalf("HTTPStatus = %d, want %d", ce.HTTPStatus, tc.wantCode)
			}
		})
	}

	t.Run("connection refused is network, not timeout", func(t *testing.T) {
		srv := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {}))
		url := srv.URL
		srv.Close()
		_, err := NewOpenRouterLLMService("k", url, "m").ClassifyIntent(context.Background(), "x")
		if !errors.Is(err, ErrLLMNetwork) {
			t.Fatalf("got %v, want ErrLLMNetwork", err)
		}
	})

	t.Run("valid label keeps its raw response", func(t *testing.T) {
		srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			_, _ = w.Write([]byte(completion(`"{\"intent\":\"GEJALA\"}"`)))
		}))
		defer srv.Close()
		res, err := NewOpenRouterLLMService("k", srv.URL, "m").ClassifyIntent(context.Background(), "x")
		if err != nil || res.Intent != "GEJALA" || res.RawResponse != `{"intent":"GEJALA"}` {
			t.Fatalf("res=%+v err=%v", res, err)
		}
	})
}

// Regression for the old behaviour (K-08): ProcessCommand used to turn an
// out-of-enum label into TIDAK_DIKENAL. It must now fail, with no router
// response at all, so the fault is counted as a classification failure.
// pool and notification services are nil on purpose: a failed classification
// must return before any of them is touched.
func TestProcessCommand_OutOfEnumIsFailureNotTidakDikenal(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = w.Write([]byte(`{"choices":[{"message":{"content":"{\"intent\":\"NGOBROL\"}"}}]}`))
	}))
	defer srv.Close()

	voice := NewVoiceService(nil, NewOpenRouterLLMService("k", srv.URL, "m"), nil, nil)
	resp, err := voice.ProcessCommand(context.Background(), "hw-user", "apa kabar", 0)
	if resp != nil {
		t.Fatalf("out-of-enum label produced a router response: %+v", resp)
	}
	if !errors.Is(err, ErrOutOfEnumLabel) {
		t.Fatalf("got %v, want ErrOutOfEnumLabel", err)
	}
	var ce *ClassificationError
	if !errors.As(err, &ce) || ce.Class != LLMFailureOutOfEnum {
		t.Fatalf("failure class not preserved through ProcessCommand: %v", err)
	}
}
