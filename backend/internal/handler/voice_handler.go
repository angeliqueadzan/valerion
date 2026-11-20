package handler

import (
	"errors"
	"log"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
)

type VoiceHandler struct {
	voiceService *service.VoiceService
}

func NewVoiceHandler(voiceService *service.VoiceService) *VoiceHandler {
	return &VoiceHandler{voiceService: voiceService}
}

// ProcessCommand backs POST /voice/process — one STT transcript in, one
// deterministic router response out (AGENTS.md <intent-routing>).
func (h *VoiceHandler) ProcessCommand(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.VoiceProcessRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	// NFR-01: total_ms is the backend half of the end-to-end number. The
	// client-side remainder (STT, network, render) is measured on a device.
	start := time.Now()
	resp, err := h.voiceService.ProcessCommand(c.Request.Context(), userID.(string), req.Transcript, req.ConsecutiveUnknown)
	totalMS := time.Since(start).Milliseconds()
	if err != nil {
		// STT and classification errors are distinct; this is a classification
		// failure (AGENTS.md <logging>). 502 = upstream LLM problem.
		//
		// The body is a fixed code plus the failure class, never err.Error():
		// the upstream message can contain provider internals or echo the
		// transcript. The client does not branch on failure_class — every
		// classification failure takes the same path there (count it; two in
		// a row escalate to the SOS UI) — it is exposed for diagnosis only.
		body := gin.H{"error": "classification_failed"}
		var ce *service.ClassificationError
		if errors.As(err, &ce) {
			body["failure_class"] = string(ce.Class)
		}
		log.Printf("[Vale Voice] process failed in %d ms", totalMS)
		c.JSON(http.StatusBadGateway, body)
		return
	}
	log.Printf("[Vale Voice] process ok in %d ms (intent=%s)", totalMS, resp.Intent)
	c.JSON(http.StatusOK, resp)
}
