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
) *gin.Engine {
	r := gin.Default()
	r.Use(middleware.CORSMiddleware())

	authHandler := handler.NewAuthHandler(authService)
	profileHandler := handler.NewProfileHandler(profileService)
	pairingHandler := handler.NewPairingHandler(pairingService)
	medicationHandler := handler.NewMedicationHandler(medicationService)
	emergencyHandler := handler.NewEmergencyHandler(emergencyService)
	voiceHandler := handler.NewVoiceHandler(voiceService)
	guardianActivityHandler := handler.NewGuardianActivityHandler(guardianActivityService)
	guardianNotificationHandler := handler.NewGuardianNotificationHandler(guardianNotificationService)

	auth := r.Group("/api/v1/auth")
	{
		auth.POST("/register", authHandler.RegisterOrLogin)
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
		protected.GET("/heart-warrior/profile", middleware.RoleMiddleware("heart_warrior"), profileHandler.GetHeartWarriorProfile)

		protected.GET("/pairing/status", pairingHandler.GetStatus)
		protected.GET("/pairing/my-code", middleware.RoleMiddleware("heart_warrior"), pairingHandler.GetMyCode)
		protected.POST("/pairing/link", middleware.RoleMiddleware("guardian"), pairingHandler.LinkGuardian)

		// Medication (FR-06, FR-07, FR-08)
		protected.POST("/medications", medicationHandler.CreateSchedule)
		protected.GET("/medications", medicationHandler.GetSchedules)
		protected.POST("/medications/:id/adherence", medicationHandler.RecordAdherence)
		protected.GET("/medications/:id/adherence-instruction", medicationHandler.GetAdherenceInstruction)

		// Clinical Report (FR-17)
		protected.GET("/medications/report", medicationHandler.GetReport)

		// Emergency (FR-04, FR-05, FR-20)
		protected.POST("/emergency/sos", emergencyHandler.TriggerSOS)
		protected.POST("/emergency/yellow-alert", emergencyHandler.TriggerYellowAlert)
		protected.GET("/emergency/alerts", emergencyHandler.GetAlerts)
		protected.PUT("/emergency/alerts/:id/status", emergencyHandler.UpdateAlertStatus)

		// FCM (FR-14)
		protected.POST("/emergency/fcm-token", emergencyHandler.RegisterFCMToken)

		// Voice (FR-09, FR-10, FR-11)
		protected.POST("/voice/process", voiceHandler.ProcessCommand)

		// Guardian Aktivitas tab
		protected.GET("/guardian/activity-log", middleware.RoleMiddleware("guardian"), guardianActivityHandler.GetActivityLog)

		// Guardian Notifikasi tab
		protected.GET("/guardian/notifications", middleware.RoleMiddleware("guardian"), guardianNotificationHandler.GetNotifications)
		protected.PATCH("/guardian/notifications/:id/read", middleware.RoleMiddleware("guardian"), guardianNotificationHandler.MarkRead)
		protected.PATCH("/guardian/notifications/read-all", middleware.RoleMiddleware("guardian"), guardianNotificationHandler.MarkAllRead)
	}

	return r
}
