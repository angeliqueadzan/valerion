package router

import (
	"github.com/angelique/valerion-backend/internal/handler"
	"github.com/angelique/valerion-backend/internal/middleware"
	"github.com/angelique/valerion-backend/internal/service"
	"github.com/gin-gonic/gin"
)

func Setup(
	authService *service.AuthService,
	profileService *service.ProfileService,
	pairingService *service.PairingService,
	medicationService *service.MedicationService,
	emergencyService *service.EmergencyService,
	voiceService *service.VoiceService,
	guardianActivityService *service.GuardianActivityService,
	guardianNotificationService *service.GuardianNotificationService,
	savedLocationService *service.SavedLocationService,
	allowedOrigins []string,
) *gin.Engine {
	r := gin.Default()
	r.Use(middleware.CORSMiddleware(allowedOrigins))

	authHandler := handler.NewAuthHandler(authService)
	profileHandler := handler.NewProfileHandler(profileService)
	pairingHandler := handler.NewPairingHandler(pairingService)
	medicationHandler := handler.NewMedicationHandler(medicationService)
	emergencyHandler := handler.NewEmergencyHandler(emergencyService)
	voiceHandler := handler.NewVoiceHandler(voiceService)
	guardianActivityHandler := handler.NewGuardianActivityHandler(guardianActivityService)
	guardianNotificationHandler := handler.NewGuardianNotificationHandler(guardianNotificationService)
	savedLocationHandler := handler.NewSavedLocationHandler(savedLocationService, guardianNotificationService)

	auth := r.Group("/api/v1/auth")
	{
		auth.POST("/register", authHandler.RegisterOrLogin)
		// No JWT middleware by design: this replaces an already-expired
		// session JWT, authenticated by a verified Firebase ID token (K-07).
		auth.POST("/refresh", authHandler.Refresh)
	}

	// HW live location — deliberately OUTSIDE /api/v1: the native Android
	// FallGuardService PATCHes {origin}/heart-warrior/location (origin has
	// no /api/v1 prefix), so the route lives here to match the shipped
	// client instead of forcing a native change.
	hwLocation := r.Group("/heart-warrior")
	hwLocation.Use(middleware.AuthMiddleware(authService))
	{
		hwLocation.PATCH("/location", middleware.RoleMiddleware("heart_warrior"), savedLocationHandler.UpdateHWLocation)
		hwLocation.PATCH("/battery", middleware.RoleMiddleware("heart_warrior"), savedLocationHandler.UpdateHWBattery)
	}

	protected := r.Group("/api/v1")
	protected.Use(middleware.AuthMiddleware(authService))
	{
		protected.POST("/auth/role", authHandler.SelectRole)
		protected.GET("/auth/me", authHandler.GetProfile)

		protected.POST("/profile/heart-warrior", profileHandler.CreateHeartWarriorProfile)
		protected.POST("/profile/guardian", profileHandler.CreateGuardianProfile)
		protected.GET("/profile", profileHandler.GetProfile)
		protected.PUT("/heart-warrior/profile", middleware.RoleMiddleware("guardian"), profileHandler.UpdateHeartWarriorProfile)
		// No RoleMiddleware: GetHeartWarriorProfile branches on role itself —
		// HW gets their own record, Guardian gets one linked HW's record
		// (heart_warrior_id required + ownership-checked), same pattern as
		// GetSchedules/GetReport/GetActivityLog elsewhere in this router.
		protected.GET("/heart-warrior/profile", profileHandler.GetHeartWarriorProfile)

		protected.GET("/pairing/status", pairingHandler.GetStatus)
		protected.GET("/pairing/my-code", middleware.RoleMiddleware("heart_warrior"), pairingHandler.GetMyCode)
		protected.POST("/pairing/link", middleware.RoleMiddleware("guardian"), pairingHandler.LinkGuardian)
		protected.GET("/guardian/heart-warriors", middleware.RoleMiddleware("guardian"), pairingHandler.ListHeartWarriors)
		protected.DELETE("/guardian/heart-warriors/:id", middleware.RoleMiddleware("guardian"), pairingHandler.UnlinkHeartWarrior)

		// Medication — FR-09 (schedule), FR-10 (reminder), FR-11 (adherence)
		protected.POST("/medications", medicationHandler.CreateSchedule)
		protected.GET("/medications", medicationHandler.GetSchedules)
		protected.GET("/medications/today", medicationHandler.GetTodayStatus)
		protected.PUT("/medications/:id", middleware.RoleMiddleware("guardian"), medicationHandler.UpdateSchedule)
		protected.DELETE("/medications/:id", middleware.RoleMiddleware("guardian"), medicationHandler.DeleteSchedule)
		protected.POST("/medications/:id/adherence", medicationHandler.RecordAdherence)
		protected.GET("/medications/:id/adherence-instruction", medicationHandler.GetAdherenceInstruction)

		// Clinical Report (FR-12)
		protected.GET("/medications/report", medicationHandler.GetReport)

		// Emergency — FR-06 (SOS/Red Alert), FR-07 (Yellow Alert)
		protected.POST("/emergency/sos", emergencyHandler.TriggerSOS)
		protected.POST("/emergency/yellow-alert", emergencyHandler.TriggerYellowAlert)
		protected.GET("/emergency/alerts", emergencyHandler.GetAlerts)
		protected.PUT("/emergency/alerts/:id/status", emergencyHandler.UpdateAlertStatus)

		// Fall cancellations - dismissed-detection ground truth for Bab 4 *and*
		// FR-05/FR-22: surfaced in the Guardian activity timeline. Written by HW
		// only; read via GET /guardian/activity-log (Guardian role, ownership-checked).
		protected.POST("/emergency/fall-cancelled", middleware.RoleMiddleware("heart_warrior"), emergencyHandler.RecordFallCancellation)
		protected.GET("/emergency/fall-cancelled", middleware.RoleMiddleware("heart_warrior"), emergencyHandler.GetFallCancellations)

		// Monitor service (FR-26): the HW's device reports that its FallGuard
		// foreground service stopped without a logout. HW role only — a
		// device reports for itself, identified by its JWT.
		protected.POST("/emergency/monitoring-stopped", middleware.RoleMiddleware("heart_warrior"), emergencyHandler.ReportMonitoringStopped)
		protected.POST("/emergency/status-notice", middleware.RoleMiddleware("heart_warrior"), emergencyHandler.ReportStatusNotice)

		// FCM device token — delivery infrastructure for FR-06/FR-07 (NFR-02)
		protected.POST("/emergency/fcm-token", emergencyHandler.RegisterFCMToken)

		// Voice — FR-13 (STT, client-side), FR-14 (classification), FR-15 (intent
		// router), FR-16 (SOS fallback), FR-17 (command log)
		protected.POST("/voice/process", voiceHandler.ProcessCommand)

		// Guardian Aktivitas tab
		protected.GET("/guardian/activity-log", middleware.RoleMiddleware("guardian"), guardianActivityHandler.GetActivityLog)

		// Guardian Notifikasi tab
		protected.GET("/guardian/notifications", middleware.RoleMiddleware("guardian"), guardianNotificationHandler.GetNotifications)
		protected.PATCH("/guardian/notifications/:id/read", middleware.RoleMiddleware("guardian"), guardianNotificationHandler.MarkRead)
		protected.PATCH("/guardian/notifications/read-all", middleware.RoleMiddleware("guardian"), guardianNotificationHandler.MarkAllRead)

		// Guardian live-map GPS lookup — latest hw_locations row for one
		// linked HW (404 "Lokasi belum tersedia" when never reported).
		protected.GET("/guardian/heart-warrior-location", middleware.RoleMiddleware("guardian"), savedLocationHandler.GetHWLocation)
		protected.GET("/guardian/reverse-geocode", middleware.RoleMiddleware("guardian"), savedLocationHandler.ReverseGeocode)

		// Saved locations (L10: Home required, Office/Hospital optional,
		// custom unlimited). Guardian-managed, per linked HW — every call
		// carries heart_warrior_id and is ownership-checked in the service.
		protected.GET("/guardian/saved-locations", middleware.RoleMiddleware("guardian"), savedLocationHandler.GetForGuardian)
		protected.POST("/guardian/saved-locations", middleware.RoleMiddleware("guardian"), savedLocationHandler.Create)
		protected.DELETE("/guardian/saved-locations/:id", middleware.RoleMiddleware("guardian"), savedLocationHandler.Delete)
	}

	return r
}
