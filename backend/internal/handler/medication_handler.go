package handler

import (
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
)

type MedicationHandler struct {
	medicationService *service.MedicationService
}

func NewMedicationHandler(medicationService *service.MedicationService) *MedicationHandler {
	return &MedicationHandler{medicationService: medicationService}
}

// CreateSchedule backs POST /medications. Guardian-only in practice — the
// service resolves the linked HW; a HW caller has no linked HW and is rejected.
// heart_warrior_id is required as a query param — a Guardian may have more
// than one linked HW.
func (h *MedicationHandler) CreateSchedule(c *gin.Context) {
	userID, _ := c.Get("user_id")
	heartWarriorID := c.Query("heart_warrior_id")

	var req model.CreateMedicationScheduleRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	schedule, err := h.medicationService.CreateSchedule(c.Request.Context(), userID.(string), heartWarriorID, &req)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, schedule)
}

// GetSchedules backs GET /medications. For a Guardian caller, heart_warrior_id
// is required as a query param — a Guardian may have more than one linked HW.
func (h *MedicationHandler) GetSchedules(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	heartWarriorID := c.Query("heart_warrior_id")

	schedules, err := h.medicationService.GetSchedules(c.Request.Context(), userID.(string), role.(string), heartWarriorID)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": schedules})
}

func (h *MedicationHandler) RecordAdherence(c *gin.Context) {
	userID, _ := c.Get("user_id")
	scheduleID := c.Param("id")

	var req model.RecordAdherenceRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		// Body is optional (scheduled_for only) — tolerate an empty/absent body.
		req = model.RecordAdherenceRequest{}
	}

	record, err := h.medicationService.RecordAdherence(c.Request.Context(), userID.(string), scheduleID, &req)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, record)
}

func (h *MedicationHandler) GetAdherenceInstruction(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	scheduleID := c.Param("id")

	instruction, err := h.medicationService.GetAdherenceInstruction(c.Request.Context(), userID.(string), role.(string), scheduleID)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, instruction)
}

// GetReport backs GET /medications/report. For a Guardian caller,
// heart_warrior_id is required as a query param — a Guardian may have more
// than one linked HW.
func (h *MedicationHandler) GetReport(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	heartWarriorID := c.Query("heart_warrior_id")
	period := c.DefaultQuery("period", "week")

	report, err := h.medicationService.GetReport(c.Request.Context(), userID.(string), role.(string), heartWarriorID, period)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, report)
}
