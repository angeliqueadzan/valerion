package handler

import (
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
func (h *MedicationHandler) CreateSchedule(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.CreateMedicationScheduleRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	schedule, err := h.medicationService.CreateSchedule(c.Request.Context(), userID.(string), &req)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, schedule)
}

func (h *MedicationHandler) GetSchedules(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")

	schedules, err := h.medicationService.GetSchedules(c.Request.Context(), userID.(string), role.(string))
	if err != nil {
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
	scheduleID := c.Param("id")

	instruction, err := h.medicationService.GetAdherenceInstruction(c.Request.Context(), scheduleID)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, instruction)
}

func (h *MedicationHandler) GetReport(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")
	period := c.DefaultQuery("period", "week")

	report, err := h.medicationService.GetReport(c.Request.Context(), userID.(string), role.(string), period)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, report)
}
