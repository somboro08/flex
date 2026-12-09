package services

import (
	"context"
	"errors"
	"sync"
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

	go n.pushToUser(notification.ID, notification.UserID, notification.Title, notification.Body, badge, data)
}

// NotifyMany stores and pushes the same notification to several users.
// Callers usually run it in a goroutine with a background context.
func (n *Notifier) NotifyMany(ctx context.Context, userIDs []uuid.UUID, notifType models.NotificationType, title, body string, refID *string) {
	for _, userID := range userIDs {
		n.Notify(ctx, userID, notifType, title, body, refID)
	}
}

// notifyWorkers bounds the number of concurrent FCM calls during a broadcast.
const notifyWorkers = 8

// claimChunk keeps ClaimForPush under PostgreSQL's bind-parameter limit.
const claimChunk = 500

// NotifyUsers stores the same notification for many users and pushes it to
// every registered device. Rows and device lookups are batched, and FCM calls
// run through a small worker pool so a broadcast to every user stays
// efficient. It is intended to run in the background from the admin handler.
func (n *Notifier) NotifyUsers(ctx context.Context, userIDs []uuid.UUID, notifType models.NotificationType, title, body string, refID *string) (int, error) {
	if n == nil || n.repo == nil || len(userIDs) == 0 {
		return 0, nil
	}

	unique := make([]uuid.UUID, 0, len(userIDs))
	seen := make(map[uuid.UUID]struct{}, len(userIDs))
	for _, userID := range userIDs {
		if userID == uuid.Nil {
			continue
		}
		if _, ok := seen[userID]; ok {
			continue
		}
		seen[userID] = struct{}{}
		unique = append(unique, userID)
	}
	if len(unique) == 0 {
		return 0, nil
	}

	notifs := make([]models.Notification, 0, len(unique))
	notifIDByUser := make(map[uuid.UUID]uuid.UUID, len(unique))
	for _, userID := range unique {
		notif := models.Notification{
			ID:     uuid.New(),
			UserID: userID,
			Type:   notifType,
			Title:  title,
			Body:   body,
			RefID:  refID,
		}
		notifs = append(notifs, notif)
		notifIDByUser[userID] = notif.ID
	}

	if err := n.repo.CreateMany(ctx, notifs); err != nil {
		return 0, err
	}

	if n.push == nil || !n.push.Enabled() || n.tokens == nil {
		return len(unique), nil
	}

	tokens, err := n.tokens.FindByUserIDs(ctx, unique)
	if err != nil {
		return len(unique), err
	}
	if len(tokens) == 0 {
		// Nothing to push right now: leave push_sent_at NULL so the next
		// sign-in catch-up delivers these notifications.
		return len(unique), nil
	}

	// Only claim notifications for users that actually have a device, so a
	// later catch-up still handles the others.
	usersWithTokens := make(map[uuid.UUID]struct{}, len(tokens))
	claimIDs := make([]uuid.UUID, 0, len(tokens))
	for _, device := range tokens {
		if _, ok := usersWithTokens[device.UserID]; ok {
			continue
		}
		usersWithTokens[device.UserID] = struct{}{}
		if notifID, ok := notifIDByUser[device.UserID]; ok {
			claimIDs = append(claimIDs, notifID)
		}
	}

	claimed, err := n.claimAll(ctx, claimIDs)
	if err != nil {
		return len(unique), err
	}

	badges, err := n.repo.CountUnreadByUsers(ctx, unique)
	if err != nil {
		// Badges are cosmetic; delivery must still proceed.
		log.Warn().Err(err).Msg("failed to compute unread badges for broadcast")
		badges = map[uuid.UUID]int{}
	}

	var mu sync.Mutex
	delivered := make(map[uuid.UUID]struct{}, len(claimed))
	sem := make(chan struct{}, notifyWorkers)
	var wg sync.WaitGroup

	for _, device := range tokens {
		notifID, ok := notifIDByUser[device.UserID]
		if !ok {
			continue
		}
		if _, ok := claimed[notifID]; !ok {
			// Already delivered by another path, or not claimable.
			continue
		}

		device := device
		data := map[string]string{
			"notificationId": notifID.String(),
			"type":           string(notifType),
		}
		if refID != nil {
			data["refId"] = *refID
		}

		wg.Add(1)
		sem <- struct{}{}
		go func() {
			defer wg.Done()
			defer func() { <-sem }()

			if sendErr := n.push.Send(ctx, device.Token, title, body, badges[device.UserID], data); sendErr != nil {
				n.handlePushError(ctx, sendErr, device)
				return
			}

			mu.Lock()
			delivered[notifID] = struct{}{}
			mu.Unlock()
		}()
	}
	wg.Wait()

	n.releaseUndelivered(ctx, claimed, delivered)

	return len(unique), nil
}

// CatchUp delivers unread notifications that never reached a device. Call it
// after a device registers — on sign-in or app start — so notifications
// created while the user was signed out still appear in the native
// notification bar. Notifications already delivered are never sent twice.
func (n *Notifier) CatchUp(ctx context.Context, userID uuid.UUID) (int, error) {
	if n == nil || n.repo == nil || n.push == nil || !n.push.Enabled() || n.tokens == nil {
		return 0, nil
	}
	if userID == uuid.Nil {
		return 0, nil
	}

	tokens, err := n.tokens.FindByUserID(ctx, userID)
	if err != nil {
		return 0, err
	}
	if len(tokens) == 0 {
		return 0, nil
	}

	notifs, err := n.repo.FindUnpushedUnread(ctx, userID, 50)
	if err != nil {
		return 0, err
	}
	if len(notifs) == 0 {
		return 0, nil
	}

	ids := make([]uuid.UUID, 0, len(notifs))
	for _, notif := range notifs {
		ids = append(ids, notif.ID)
	}
	claimed, err := n.claimAll(ctx, ids)
	if err != nil {
		return 0, err
	}

	var badge int
	if count, err := n.repo.CountUnread(ctx, userID); err == nil {
		badge = int(count)
	}

	delivered := make(map[uuid.UUID]struct{}, len(claimed))
	for _, notif := range notifs {
		if _, ok := claimed[notif.ID]; !ok {
			continue
		}

		data := map[string]string{
			"notificationId": notif.ID.String(),
			"type":           string(notif.Type),
		}
		if notif.RefID != nil {
			data["refId"] = *notif.RefID
		}

		for _, device := range tokens {
			if sendErr := n.push.Send(ctx, device.Token, notif.Title, notif.Body, badge, data); sendErr != nil {
				n.handlePushError(ctx, sendErr, device)
				continue
			}
			delivered[notif.ID] = struct{}{}
		}
	}

	n.releaseUndelivered(ctx, claimed, delivered)

	return len(delivered), nil
}

// claimAll claims notification IDs in chunks and returns the set it owns.
func (n *Notifier) claimAll(ctx context.Context, ids []uuid.UUID) (map[uuid.UUID]struct{}, error) {
	claimed := make(map[uuid.UUID]struct{}, len(ids))
	for start := 0; start < len(ids); start += claimChunk {
		end := start + claimChunk
		if end > len(ids) {
			end = len(ids)
		}
		part, err := n.repo.ClaimForPush(ctx, ids[start:end])
		if err != nil {
			return claimed, err
		}
		for _, id := range part {
			claimed[id] = struct{}{}
		}
	}
	return claimed, nil
}

// releaseUndelivered frees the claim on notifications that reached no device,
// so a later sign-in can retry them.
func (n *Notifier) releaseUndelivered(ctx context.Context, claimed map[uuid.UUID]struct{}, delivered map[uuid.UUID]struct{}) {
	release := make([]uuid.UUID, 0, len(claimed))
	for id := range claimed {
		if _, ok := delivered[id]; !ok {
			release = append(release, id)
		}
	}
	if len(release) == 0 {
		return
	}
	if err := n.repo.ReleasePush(ctx, release); err != nil {
		log.Warn().Err(err).Int("notifications", len(release)).Msg("failed to release undelivered push claims")
	}
}

// handlePushError drops stale device tokens and logs transient failures.
func (n *Notifier) handlePushError(ctx context.Context, sendErr error, device models.DeviceToken) {
	var pushErr *PushError
	if errors.As(sendErr, &pushErr) && pushErr.Unregistered {
		// The app was uninstalled or the token was rotated: drop it.
		if delErr := n.tokens.DeleteByID(ctx, device.ID); delErr != nil {
			log.Warn().Err(delErr).Msg("failed to delete stale device token")
		}
		return
	}
	log.Warn().Err(sendErr).Str("user_id", device.UserID.String()).Msg("failed to send push notification")
}

func (n *Notifier) pushToUser(notificationID, userID uuid.UUID, title, body string, badge int, data map[string]string) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()

	tokens, err := n.tokens.FindByUserID(ctx, userID)
	if err != nil {
		log.Warn().Err(err).Str("user_id", userID.String()).Msg("failed to load device tokens")
		return
	}
	if len(tokens) == 0 {
		// No device right now: leave push_sent_at NULL for the sign-in catch-up.
		return
	}

	claimed, err := n.claimAll(ctx, []uuid.UUID{notificationID})
	if err != nil {
		log.Warn().Err(err).Str("user_id", userID.String()).Msg("failed to claim notification for push")
		return
	}

	delivered := make(map[uuid.UUID]struct{}, 1)
	for _, device := range tokens {
		if err := n.push.Send(ctx, device.Token, title, body, badge, data); err != nil {
			n.handlePushError(ctx, err, device)
			continue
		}
		delivered[notificationID] = struct{}{}
	}

	n.releaseUndelivered(ctx, claimed, delivered)
}
