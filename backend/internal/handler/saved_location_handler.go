package handler

import (
	"errors"
	"log"
	"net/http"
	"strconv"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
	"github.com/gin-gonic/gin"
)

type SavedLocationHandler struct {
	savedLocationService *service.SavedLocationService
	guardianNotification *service.GuardianNotificationService
}

func NewSavedLocationHandler(savedLocationService *service.SavedLocationService, guardianNotification *service.GuardianNotificationService) *SavedLocationHandler {
	return &SavedLocationHandler{
		savedLocationService: savedLocationService,
		guardianNotification: guardianNotification,
	}
}

// GetForGuardian backs the Guardian's saved-locations list. heart_warrior_id
// is required as a query param — a Guardian may have more than one linked HW.
func (h *SavedLocationHandler) GetForGuardian(c *gin.Context) {
	userID, _ := c.Get("user_id")
	heartWarriorID := c.Query("heart_warrior_id")
	locations, err := h.savedLocationService.GetForGuardian(c.Request.Context(), userID.(string), heartWarriorID)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": locations})
}

func (h *SavedLocationHandler) GetForHeartWarrior(c *gin.Context) {
	userID, _ := c.Get("user_id")
	locations, err := h.savedLocationService.GetForHeartWarrior(c.Request.Context(), userID.(string))
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"data": locations})
}

// Create backs the Guardian's add-saved-location action. heart_warrior_id is
// required as a query param — a Guardian may have more than one linked HW.
func (h *SavedLocationHandler) Create(c *gin.Context) {
	userID, _ := c.Get("user_id")
	heartWarriorID := c.Query("heart_warrior_id")
	var req model.CreateSavedLocationRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	location, err := h.savedLocationService.Create(c.Request.Context(), userID.(string), heartWarriorID, &req)
	if err != nil {
		if errors.Is(err, service.ErrHomeAlreadyExists) {
			c.JSON(http.StatusConflict, gin.H{"error": err.Error()})
			return
		}
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, location)
}

// Delete backs the Guardian's remove-saved-location action. heart_warrior_id
// is required as a query param — a Guardian may have more than one linked HW.
func (h *SavedLocationHandler) Delete(c *gin.Context) {
	userID, _ := c.Get("user_id")
	heartWarriorID := c.Query("heart_warrior_id")
	locationID := c.Param("id")

	if err := h.savedLocationService.Delete(c.Request.Context(), userID.(string), heartWarriorID, locationID); err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"status": "deleted"})
}

// UpdateHWLocation backs PATCH /heart-warrior/location. The HW app (and the
// native FallGuardService, which PATCHes {"latitude","longitude"} every few
// minutes) upserts its own latest GPS position; hwUserID comes from the JWT
// context, so a HW can only ever write their own row.
func (h *SavedLocationHandler) UpdateHWLocation(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.UpdateHWLocationRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	loc, err := h.savedLocationService.UpsertHWLocation(c.Request.Context(), userID.(string), req.Latitude, req.Longitude, req.BatteryLevel)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}

	// FR-08 low-battery category. hw_locations is the source of truth, so the
	// server decides here instead of trusting a client-side counter. Failure
	// is logged only: a low battery must never fail the location update.
	// Threshold comes from the service constant (audit M-9: the 15 was
	// duplicated here and would drift from the dedupe logic below it).
	if req.BatteryLevel != nil && *req.BatteryLevel <= service.LowBatteryThreshold && h.guardianNotification != nil {
		if err := h.guardianNotification.MaybeNotifyLowBattery(
			c.Request.Context(), userID.(string), *req.BatteryLevel); err != nil {
			log.Printf("[location] low-battery notification failed: %v", err)
		}
	}

	c.JSON(http.StatusOK, loc)
}

// UpdateHWBattery backs PATCH /heart-warrior/battery: the native service
// sends it when a GPS fix is rejected as too coarse, so the Guardian's
// battery reading stays current indoors. hwUserID comes from the JWT.
func (h *SavedLocationHandler) UpdateHWBattery(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.UpdateHWBatteryRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	updated, err := h.savedLocationService.UpdateHWBattery(c.Request.Context(), userID.(string), *req.BatteryLevel)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}

	// Same FR-08 low-battery rule as the location path.
	if updated && *req.BatteryLevel <= service.LowBatteryThreshold && h.guardianNotification != nil {
		if err := h.guardianNotification.MaybeNotifyLowBattery(
			c.Request.Context(), userID.(string), *req.BatteryLevel); err != nil {
			log.Printf("[battery] low-battery notification failed: %v", err)
		}
	}

	c.JSON(http.StatusOK, gin.H{"updated": updated})
}

// GetHWLocation backs the Guardian's live-map GPS lookup. heart_warrior_id is
// required as a query param — a Guardian may have more than one linked HW.
func (h *SavedLocationHandler) GetHWLocation(c *gin.Context) {
	userID, _ := c.Get("user_id")
	heartWarriorID := c.Query("heart_warrior_id")
	loc, err := h.savedLocationService.GetLatestHWLocation(c.Request.Context(), userID.(string), heartWarriorID)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	if loc == nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "Lokasi belum tersedia"})
		return
	}
	c.JSON(http.StatusOK, loc)
}

// ReverseGeocode turns ?lat=&lng= into a best-effort street address for
// Guardian SOS/alert detail sheets, keeping GEOCODING_API_KEY server-side.
func (h *SavedLocationHandler) ReverseGeocode(c *gin.Context) {
	lat, err := strconv.ParseFloat(c.Query("lat"), 64)
	if err != nil || lat < -90 || lat > 90 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "lat tidak valid"})
		return
	}
	lng, err := strconv.ParseFloat(c.Query("lng"), 64)
	if err != nil || lng < -180 || lng > 180 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "lng tidak valid"})
		return
	}
	address := h.savedLocationService.ReverseGeocode(c.Request.Context(), lat, lng)
	c.JSON(http.StatusOK, gin.H{"address": address})
}
