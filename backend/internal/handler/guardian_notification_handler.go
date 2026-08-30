package handler

import (
	"net/http"

	"github.com/angelique/valerion-backend/internal/service"
	"github.com/gin-gonic/gin"
)

type GuardianNotificationHandler struct {
	notificationService *service.GuardianNotificationService
}

func NewGuardianNotificationHandler(notificationService *service.GuardianNotificationService) *GuardianNotificationHandler {
	return &GuardianNotificationHandler{notificationService: notificationService}
}

func (h *GuardianNotificationHandler) GetNotifications(c *gin.Context) {
	userID, _ := c.Get("user_id")
	notifications, err := h.notificationService.GetForGuardian(c.Request.Context(), userID.(string))
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": notifications})
}

func (h *GuardianNotificationHandler) MarkRead(c *gin.Context) {
	userID, _ := c.Get("user_id")
	notificationID := c.Param("id")

	if err := h.notificationService.MarkRead(c.Request.Context(), userID.(string), notificationID); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"status": "read"})
}

func (h *GuardianNotificationHandler) MarkAllRead(c *gin.Context) {
	userID, _ := c.Get("user_id")

	if err := h.notificationService.MarkAllRead(c.Request.Context(), userID.(string)); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"status": "all_read"})
}
