package handler

import (
	"errors"
	"net/http"

	"github.com/angelique/valerion-backend/internal/service"
	"github.com/gin-gonic/gin"
)

type GuardianActivityHandler struct {
	activityService *service.GuardianActivityService
}

func NewGuardianActivityHandler(activityService *service.GuardianActivityService) *GuardianActivityHandler {
	return &GuardianActivityHandler{activityService: activityService}
}

func (h *GuardianActivityHandler) GetActivityLog(c *gin.Context) {
	userID, _ := c.Get("user_id")
	heartWarriorID := c.Query("heart_warrior_id")
	period := c.DefaultQuery("period", "today")

	items, err := h.activityService.GetActivityLog(c.Request.Context(), userID.(string), heartWarriorID, period)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": items})
}
