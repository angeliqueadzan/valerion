package handler

import (
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"

	"github.com/angelique/valerion-backend/internal/service"
)

// GetStatus backs GET /pairing/status. The route is registered in the
// recovered router.go but the method was missing from the recovered
// pairing_handler.go — added here without touching that file.
//
// For a Guardian caller, heart_warrior_id is required as a query param (see
// PairingService.GetStatus) — a Guardian may have more than one linked HW.
func (h *PairingHandler) GetStatus(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	heartWarriorID := c.Query("heart_warrior_id")

	status, err := h.pairingService.GetStatus(c.Request.Context(), userID.(string), role.(string), heartWarriorID)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, status)
}
