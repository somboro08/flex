package handlers

import (
	"context"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rs/zerolog/log"
	"github.com/somboro08/flex-api/internal/middleware"
	"github.com/somboro08/flex-api/internal/models"
	"github.com/somboro08/flex-api/internal/repository"
	"github.com/somboro08/flex-api/internal/services"
	"github.com/somboro08/flex-api/pkg/response"
)

type NotificationHandler struct {
	notifRepo  *repository.NotificationRepository
	deviceRepo *repository.DeviceTokenRepository
	push       *services.PushService
	notifier   *services.Notifier
}

func NewNotificationHandler(
	notifRepo *repository.NotificationRepository,
	deviceRepo *repository.DeviceTokenRepository,
	push *services.PushService,
	notifier *services.Notifier,
) *NotificationHandler {
	return &NotificationHandler{notifRepo: notifRepo, deviceRepo: deviceRepo, push: push, notifier: notifier}
}

func (h *NotificationHandler) GetMyNotifications(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)

	notifs, err := h.notifRepo.FindByUserID(c.Request.Context(), userID)
	if err != nil {
		response.InternalError(c, "Erreur lors de la récupération des notifications")
		return
	}

	response.OK(c, "Notifications", notifs)
}

func (h *NotificationHandler) MarkRead(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)
	notifID, err := uuid.Parse(c.Param("id"))
	if err != nil {
		response.BadRequest(c, "ID de notification invalide")
		return
	}

	if err := h.notifRepo.MarkRead(c.Request.Context(), notifID, userID); err != nil {
		response.InternalError(c, "Erreur lors de la mise à jour")
		return
	}

	response.OK(c, "Notification marquée comme lue", nil)
}

func (h *NotificationHandler) MarkAllRead(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)

	if err := h.notifRepo.MarkAllRead(c.Request.Context(), userID); err != nil {
		response.InternalError(c, "Erreur lors de la mise à jour")
		return
	}

	response.OK(c, "Toutes les notifications marquées comme lues", nil)
}

func (h *NotificationHandler) UnreadCount(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)

	count, err := h.notifRepo.CountUnread(c.Request.Context(), userID)
	if err != nil {
		response.InternalError(c, "Erreur lors du comptage")
		return
	}

	response.OK(c, "Notifications non lues", gin.H{"count": count})
}

// maskToken keeps enough of a device token to identify it in diagnostics
// without exposing the full credential.
func maskToken(token string) string {
	if len(token) <= 10 {
		return token
	}
	return token[:6] + "..." + token[len(token)-4:]
}

// PushStatus reports the push configuration and the devices registered for the
// current user. The app shows this in its in-app diagnostics panel so a tester
// can verify FCM registration without adb/logcat.
func (h *NotificationHandler) PushStatus(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)

	devices, err := h.deviceRepo.FindByUserID(c.Request.Context(), userID)
	if err != nil {
		response.InternalError(c, "Erreur lors de la récupération des appareils")
		return
	}

	list := make([]gin.H, 0, len(devices))
	for _, device := range devices {
		list = append(list, gin.H{
			"token":     maskToken(device.Token),
			"platform":  device.Platform,
			"updatedAt": device.UpdatedAt,
		})
	}

	response.OK(c, "Statut des notifications push", gin.H{
		"pushConfigured": h.push != nil && h.push.Enabled(),
		"projectId":      h.push.ProjectID(),
		"deviceCount":    len(devices),
		"devices":        list,
	})
}

// SendTestPush sends a real push to every device of the current user and
// returns the exact FCM result per device. This is the fastest way to diagnose
// delivery problems from inside the app.
func (h *NotificationHandler) SendTestPush(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)

	if h.push == nil || !h.push.Enabled() {
		response.Error(c, http.StatusServiceUnavailable, "PUSH_NOT_CONFIGURED",
			"Les notifications push ne sont pas configurées sur le serveur (FIREBASE_CREDENTIALS_JSON).")
		return
	}

	devices, err := h.deviceRepo.FindByUserID(c.Request.Context(), userID)
	if err != nil {
		response.InternalError(c, "Erreur lors de la récupération des appareils")
		return
	}

	results := make([]gin.H, 0, len(devices))
	for _, device := range devices {
		sendErr := h.push.Send(
			c.Request.Context(),
			device.Token,
			"Test Flex",
			"Les notifications push fonctionnent sur cet appareil.",
			0,
			map[string]string{"type": "system", "test": "true"},
		)
		result := gin.H{
			"token":    maskToken(device.Token),
			"platform": device.Platform,
			"success":  sendErr == nil,
		}
		if sendErr != nil {
			result["error"] = sendErr.Error()
		}
		results = append(results, result)
	}

	response.OK(c, "Résultat du test push", gin.H{
		"projectId":   h.push.ProjectID(),
		"deviceCount": len(devices),
		"results":     results,
	})
}

type deviceTokenInput struct {
	Token    string `json:"token" binding:"required"`
	Platform string `json:"platform"`
}

// RegisterDeviceToken stores (or refreshes) the FCM token of the current
// device so the user can receive push notifications.
func (h *NotificationHandler) RegisterDeviceToken(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)

	var input deviceTokenInput
	if err := c.ShouldBindJSON(&input); err != nil {
		response.BadRequest(c, "Token de notification invalide")
		return
	}
	if h.deviceRepo == nil {
		response.InternalError(c, "Notifications push non configurées")
		return
	}

	platform := input.Platform
	if platform == "" {
		platform = "android"
	}

	token := &models.DeviceToken{
		UserID:   userID,
		Token:    input.Token,
		Platform: platform,
	}
	if err := h.deviceRepo.Upsert(c.Request.Context(), token); err != nil {
		response.InternalError(c, "Erreur lors de l'enregistrement du token")
		return
	}

	// The device is now reachable again: push the unread notifications that
	// were created while it was signed out or had no registered token, so they
	// also appear in the phone's native notification bar. Runs in the
	// background to keep the registration response fast.
	if h.notifier != nil {
		go func() {
			ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
			defer cancel()
			count, err := h.notifier.CatchUp(ctx, userID)
			if err != nil {
				log.Warn().Err(err).Str("user_id", userID.String()).Msg("push catch-up failed")
				return
			}
			if count > 0 {
				log.Info().Str("user_id", userID.String()).Int("notifications", count).Msg("delivered missed notifications")
			}
		}()
	}

	response.OK(c, "Token de notification enregistré", nil)
}

// UnregisterDeviceToken removes a token when the user signs out or revokes
// notification permission.
func (h *NotificationHandler) UnregisterDeviceToken(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)

	var input deviceTokenInput
	if err := c.ShouldBindJSON(&input); err != nil {
		response.BadRequest(c, "Token de notification invalide")
		return
	}
	if h.deviceRepo == nil {
		response.OK(c, "Token de notification supprimé", nil)
		return
	}

	if err := h.deviceRepo.DeleteByTokenAndUser(c.Request.Context(), input.Token, userID); err != nil {
		response.InternalError(c, "Erreur lors de la suppression du token")
		return
	}

	response.OK(c, "Token de notification supprimé", nil)
}
