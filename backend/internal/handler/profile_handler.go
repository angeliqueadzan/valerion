package handler

import (
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
)

type ProfileHandler struct {
	profileService *service.ProfileService
}

func NewProfileHandler(profileService *service.ProfileService) *ProfileHandler {
	return &ProfileHandler{profileService: profileService}
}

func (h *ProfileHandler) CreateHeartWarriorProfile(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.CreateHeartWarriorProfileRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	profile, err := h.profileService.CreateHeartWarriorProfile(c.Request.Context(), userID.(string), &req)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, profile)
}

func (h *ProfileHandler) CreateGuardianProfile(c *gin.Context) {
	userID, _ := c.Get("user_id")

	var req model.CreateGuardianProfileRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	profile, err := h.profileService.CreateGuardianProfile(c.Request.Context(), userID.(string), &req)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, profile)
}

func (h *ProfileHandler) GetProfile(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")

	profile, err := h.profileService.GetProfile(c.Request.Context(), userID.(string), role.(string))
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, profile)
}

// GetHeartWarriorProfile backs GET /heart-warrior/profile. A HW caller gets
// their own record. A Guardian caller must pass heart_warrior_id (a
// Guardian may have more than one linked HW) and gets that HW's record,
// ownership-checked — this is what the Guardian app's "Edit Data Kesehatan"
// pre-fill reads from.
func (h *ProfileHandler) GetHeartWarriorProfile(c *gin.Context) {
	userID, _ := c.Get("user_id")
	role, _ := c.Get("role")

	var profile *model.HeartWarriorProfile
	var err error
	if role.(string) == model.RoleGuardian {
		heartWarriorID := c.Query("heart_warrior_id")
		profile, err = h.profileService.GetHeartWarriorProfileForGuardian(
			c.Request.Context(), userID.(string), heartWarriorID)
	} else {
		profile, err = h.profileService.GetHeartWarriorProfile(c.Request.Context(), userID.(string))
	}
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusNotFound, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, profile)
}

// UpdateHeartWarriorProfile backs PUT /heart-warrior/profile for the Guardian
// editing one of their linked HW's health forms (RoleMiddleware guardian).
// heart_warrior_id is required as a query param — a Guardian may have more
// than one linked HW.
func (h *ProfileHandler) UpdateHeartWarriorProfile(c *gin.Context) {
	userID, _ := c.Get("user_id")
	heartWarriorID := c.Query("heart_warrior_id")

	var req model.UpdateHeartWarriorProfileRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	profile, err := h.profileService.UpdateHeartWarriorProfile(c.Request.Context(), userID.(string), heartWarriorID, &req)
	if err != nil {
		if errors.Is(err, service.ErrNotLinkedToGuardian) {
			c.JSON(http.StatusForbidden, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, profile)
}
