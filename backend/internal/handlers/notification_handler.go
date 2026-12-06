package handlers

import (
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/somboro08/flex-api/internal/middleware"
	"github.com/somboro08/flex-api/internal/models"
	"github.com/somboro08/flex-api/internal/repository"
	"github.com/somboro08/flex-api/pkg/response"
)

type NotificationHandler struct {
	notifRepo  *repository.NotificationRepository
	deviceRepo *repository.DeviceTokenRepository
}

func NewNotificationHandler(
	notifRepo *repository.NotificationRepository,
	deviceRepo *repository.DeviceTokenRepository,
) *NotificationHandler {
	return &NotificationHandler{notifRepo: notifRepo, deviceRepo: deviceRepo}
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
