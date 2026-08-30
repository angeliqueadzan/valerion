package handler

import (
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
)

type PairingHandler struct {
	pairingService *service.PairingService
}

func NewPairingHandler(pairingService *service.PairingService) *PairingHandler {
	return &PairingHandler{pairingService: pairingService}
}

func (h *PairingHandler) GetMyCode(c *gin.Context) {
	userID, _ := c.Get("user_id")
	resp, err := h.pairingService.GetOrCreateMyCode(c.Request.Context(), userID.(string))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, resp)
}

func (h *PairingHandler) LinkGuardian(c *gin.Context) {
	userID, _ := c.Get("user_id")
	var req model.LinkPairingRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	link, err := h.pairingService.LinkGuardian(c.Request.Context(), userID.(string), req.Code)
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "Kode tidak valid"})
		return
	}
	c.JSON(http.StatusOK, link)
}
