package handler

import (
	"net/http"

	"github.com/gin-gonic/gin"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
)

type EmergencyHandler struct {
	emergencyService *service.EmergencyService
}

func NewEmergencyHandler(emergencyService *service.EmergencyService) *EmergencyHandler {
	return &EmergencyHandler{emergencyService: emergencyService}
}

func (h *EmergencyHandler) TriggerSOS(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.SOSRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	alert, err := h.emergencyService.TriggerSOS(c.Request.Context(), userID.(string), &req)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, alert)
}

func (h *EmergencyHandler) TriggerYellowAlert(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.YellowAlertRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	alert, err := h.emergencyService.TriggerYellowAlert(c.Request.Context(), userID.(string), &req)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, alert)
}

func (h *EmergencyHandler) GetAlerts(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")

	alerts, err := h.emergencyService.GetAlerts(c.Request.Context(), userID.(string), role.(string))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": alerts})
}

func (h *EmergencyHandler) UpdateAlertStatus(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	alertID := c.Param("id")

	var req model.UpdateAlertStatusRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	if err := h.emergencyService.UpdateAlertStatus(c.Request.Context(), userID.(string), role.(string), alertID, req.Status); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"status": req.Status})
}

func (h *EmergencyHandler) RegisterFCMToken(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.RegisterFCMTokenRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	if err := h.emergencyService.RegisterFCMToken(c.Request.Context(), userID.(string), req.Token); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"status": "registered"})
}
