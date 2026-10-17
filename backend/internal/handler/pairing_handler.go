package handler

import (
	"net/http"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
	"github.com/gin-gonic/gin"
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
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, link)
}

// ListHeartWarriors backs GET /guardian/heart-warriors — the Guardian's own
// linked-HW list, used to populate the app's HW picker.
func (h *PairingHandler) ListHeartWarriors(c *gin.Context) {
	userID, _ := c.Get("user_id")
	warriors, err := h.pairingService.ListLinkedHeartWarriors(c.Request.Context(), userID.(string))
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": warriors})
}

// UnlinkHeartWarrior backs DELETE /guardian/heart-warriors/:id (D3) — lets
// a Guardian end a pairing, e.g. after a mistaken link or a patient moving
// to a different caregiver.
func (h *PairingHandler) UnlinkHeartWarrior(c *gin.Context) {
	userID, _ := c.Get("user_id")
	heartWarriorID := c.Param("id")
	if heartWarriorID == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "heart_warrior_id wajib diisi"})
		return
	}

	if err := h.pairingService.UnlinkHeartWarrior(c.Request.Context(), userID.(string), heartWarriorID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.Status(http.StatusNoContent)
}
