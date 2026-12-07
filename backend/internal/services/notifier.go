package services

import (
	"context"
	"errors"
	"time"

	"github.com/google/uuid"
	"github.com/rs/zerolog/log"
	"github.com/somboro08/flex-api/internal/models"
	"github.com/somboro08/flex-api/internal/repository"
)

// Notifier is a small helper used by handlers to create notifications.
//
// When Firebase is configured it also delivers the notification to every
// device registered by the user. Push delivery runs in the background so a
// slow FCM call never delays the API response.
type Notifier struct {
	repo   *repository.NotificationRepository
	tokens *repository.DeviceTokenRepository
	push   *PushService
}

func NewNotifier(
	repo *repository.NotificationRepository,
	tokens *repository.DeviceTokenRepository,
	push *PushService,
) *Notifier {
	return &Notifier{repo: repo, tokens: tokens, push: push}
}

func (n *Notifier) Notify(ctx context.Context, userID uuid.UUID, notifType models.NotificationType, title, body string, refID *string) {
	if n == nil || n.repo == nil || userID == uuid.Nil {
		return
	}
	notification := &models.Notification{
		ID:     uuid.New(),
		UserID: userID,
		Type:   notifType,
		Title:  title,
		Body:   body,
		RefID:  refID,
	}
	if err := n.repo.Create(ctx, notification); err != nil {
		log.Warn().Err(err).Str("user_id", userID.String()).Msg("failed to store notification")
		return
	}

	if n.push == nil || !n.push.Enabled() || n.tokens == nil {
		return
	}

	data := map[string]string{
		"notificationId": notification.ID.String(),
		"type":           string(notification.Type),
	}
	if notification.RefID != nil {
		data["refId"] = *notification.RefID
	}

	// The unread count is sent as the launcher badge so the app icon shows
	// the number of pending items even when the app is in the background.
	var badge int
	if count, err := n.repo.CountUnread(ctx, userID); err == nil {
		badge = int(count)
	}

	go n.pushToUser(notification.UserID, notification.Title, notification.Body, badge, data)
}

// NotifyMany stores and pushes the same notification to several users.
// Callers usually run it in a goroutine with a background context.
func (n *Notifier) NotifyMany(ctx context.Context, userIDs []uuid.UUID, notifType models.NotificationType, title, body string, refID *string) {
	for _, userID := range userIDs {
		n.Notify(ctx, userID, notifType, title, body, refID)
	}
}

func (n *Notifier) pushToUser(userID uuid.UUID, title, body string, badge int, data map[string]string) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()

	tokens, err := n.tokens.FindByUserID(ctx, userID)
	if err != nil {
		log.Warn().Err(err).Str("user_id", userID.String()).Msg("failed to load device tokens")
		return
	}

	for _, device := range tokens {
		if err := n.push.Send(ctx, device.Token, title, body, badge, data); err != nil {
			var pushErr *PushError
			if errors.As(err, &pushErr) && pushErr.Unregistered {
				// The app was uninstalled or the token was rotated: drop it.
				if delErr := n.tokens.DeleteByID(ctx, device.ID); delErr != nil {
					log.Warn().Err(delErr).Msg("failed to delete stale device token")
				}
				continue
			}
			log.Warn().Err(err).Str("user_id", userID.String()).Msg("failed to send push notification")
		}
	}
}
