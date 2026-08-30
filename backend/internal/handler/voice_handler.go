package handler

import (
	"net/http"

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

	resp, err := h.voiceService.ProcessCommand(c.Request.Context(), userID.(string), req.Transcript, req.ConsecutiveUnknown)
	if err != nil {
		// STT and classification errors are distinct; this is a classification
		// failure (AGENTS.md <logging>). 502 = upstream LLM problem.
		c.JSON(http.StatusBadGateway, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, resp)
}
