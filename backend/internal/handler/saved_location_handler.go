package handler

import (
	"errors"
	"net/http"

	"github.com/angelique/valerion-backend/internal/model"
	"github.com/angelique/valerion-backend/internal/service"
	"github.com/gin-gonic/gin"
)

type SavedLocationHandler struct {
	savedLocationService *service.SavedLocationService
}

func NewSavedLocationHandler(savedLocationService *service.SavedLocationService) *SavedLocationHandler {
	return &SavedLocationHandler{savedLocationService: savedLocationService}
}

func (h *SavedLocationHandler) GetForGuardian(c *gin.Context) {
	userID, _ := c.Get("user_id")
	locations, err := h.savedLocationService.GetForGuardian(c.Request.Context(), userID.(string))
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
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

func (h *SavedLocationHandler) Create(c *gin.Context) {
	userID, _ := c.Get("user_id")
	var req model.CreateSavedLocationRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}

	location, err := h.savedLocationService.Create(c.Request.Context(), userID.(string), &req)
	if err != nil {
		if errors.Is(err, service.ErrHomeAlreadyExists) {
			c.JSON(http.StatusConflict, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, location)
}

func (h *SavedLocationHandler) Delete(c *gin.Context) {
	userID, _ := c.Get("user_id")
	locationID := c.Param("id")

	if err := h.savedLocationService.Delete(c.Request.Context(), userID.(string), locationID); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"status": "deleted"})
}

func (h *SavedLocationHandler) GetHWLocation(c *gin.Context) {
	userID, _ := c.Get("user_id")
	loc, err := h.savedLocationService.GetLatestHWLocation(c.Request.Context(), userID.(string))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	if loc == nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "Lokasi belum tersedia"})
		return
	}
	c.JSON(http.StatusOK, loc)
}
