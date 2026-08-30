package handler

import (
	"net/http"

	"github.com/gin-gonic/gin"
)

// GetStatus backs GET /pairing/status. The route is registered in the
// recovered router.go but the method was missing from the recovered
// pairing_handler.go — added here without touching that file.
func (h *PairingHandler) GetStatus(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")

	status, err := h.pairingService.GetStatus(c.Request.Context(), userID.(string), role.(string))
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, status)
}
