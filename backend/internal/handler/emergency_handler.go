package handler

import (
	"errors"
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
	if errors.Is(err, service.ErrTestSOSNotAllowed) {
		c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
		return
	}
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

// GetAlerts backs GET /emergency/alerts. For a Guardian caller,
// heart_warrior_id is required as a query param — a Guardian may have more
// than one linked HW.
func (h *EmergencyHandler) GetAlerts(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	heartWarriorID := c.Query("heart_warrior_id")

	alerts, err := h.emergencyService.GetAlerts(c.Request.Context(), userID.(string), role.(string), heartWarriorID)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": alerts})
}

// UpdateAlertStatus backs PUT /emergency/alerts/:id/status. For a Guardian
// caller, heart_warrior_id is required as a query param — a Guardian may
// have more than one linked HW.
func (h *EmergencyHandler) UpdateAlertStatus(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	heartWarriorID := c.Query("heart_warrior_id")
	alertID := c.Param("id")

	var req model.UpdateAlertStatusRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	if err := h.emergencyService.UpdateAlertStatus(c.Request.Context(), userID.(string), role.(string), heartWarriorID, alertID, req.Status); err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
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

// ReportMonitoringStopped backs POST /emergency/monitoring-stopped (FR-26):
// the Heart Warrior's device reports that its FallGuard foreground service
// stopped without a logout. Called natively (NativeSosClient), from the
// service's onDestroy hook and from the 15-minute watchdog. No request body:
// the reporter's identity is the JWT.
func (h *EmergencyHandler) ReportMonitoringStopped(c *gin.Context) {
	userID, _ := c.Get("user_id")

	result, err := h.emergencyService.ReportMonitoringStopped(c.Request.Context(), userID.(string))
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "gagal mencatat pemantauan terhenti"})
		return
	}
	c.JSON(http.StatusOK, result)
}

// ReportStatusNotice backs POST /emergency/status-notice: the Heart Warrior's
// device reports that the user logged out or turned location off, and the
// Guardian gets a calm informational push (never an alarm).
func (h *EmergencyHandler) ReportStatusNotice(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.StatusNoticeRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	result, err := h.emergencyService.ReportStatusNotice(c.Request.Context(), userID.(string), req.Kind)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "gagal mengirim pemberitahuan status"})
		return
	}
	c.JSON(http.StatusOK, result)
}

// RecordFallCancellation backs POST /emergency/fall-cancelled. The Flutter
// FallGuard provider calls this (best-effort) when HW dismisses a fall
// countdown — it turns the previously silent client call into stored
// ground-truth rows for Bab 4 evaluation.
func (h *EmergencyHandler) RecordFallCancellation(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.FallCancellationRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	cancellation, err := h.emergencyService.RecordFallCancellation(c.Request.Context(), userID.(string), req.DetectedAt)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, cancellation)
}

// GetFallCancellations backs GET /emergency/fall-cancelled — the HW's own
// dismissed-detection log for Bab 4 analysis. The Guardian sees the same
// rows through GET /guardian/activity-log (FR-05/FR-22), not this endpoint.
func (h *EmergencyHandler) GetFallCancellations(c *gin.Context) {
	userID, _ := c.Get("user_id")

	cancellations, err := h.emergencyService.GetFallCancellations(c.Request.Context(), userID.(string))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": cancellations})
}
