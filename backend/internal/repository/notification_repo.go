package repository

import (
	"context"

	"github.com/google/uuid"
	"github.com/somboro08/flex-api/internal/models"
	"gorm.io/gorm"
)

type NotificationRepository struct {
	db *gorm.DB
}

func NewNotificationRepository(db *gorm.DB) *NotificationRepository {
	return &NotificationRepository{db: db}
}

func (r *NotificationRepository) Create(ctx context.Context, n *models.Notification) error {
	return r.db.WithContext(ctx).Create(n).Error
}

// CreateMany inserts one row per user in a single batched statement. It is
// used for admin broadcasts so a large audience does not mean one round-trip
// per user.
func (r *NotificationRepository) CreateMany(ctx context.Context, notifs []models.Notification) error {
	if len(notifs) == 0 {
		return nil
	}
	// Stay well below PostgreSQL's bind-parameter limit (10 columns x 500).
	return r.db.WithContext(ctx).CreateInBatches(notifs, 500).Error
}

// FindUnpushedUnread returns the unread notifications that never reached one
// of the user's devices. They are delivered when the user signs in again.
func (r *NotificationRepository) FindUnpushedUnread(ctx context.Context, userID uuid.UUID, limit int) ([]models.Notification, error) {
	var notifs []models.Notification
	if limit <= 0 || limit > 100 {
		limit = 50
	}
	err := r.db.WithContext(ctx).
		Where("user_id = ? AND is_read = ? AND push_sent_at IS NULL", userID, false).
		Order("created_at DESC").
		Limit(limit).
		Find(&notifs).Error
	return notifs, err
}

// ClaimForPush atomically reserves notifications for delivery and returns the
// IDs it actually claimed. A notification already claimed by a live push or
// another sign-in is skipped, so the same item is never delivered twice.
func (r *NotificationRepository) ClaimForPush(ctx context.Context, ids []uuid.UUID) ([]uuid.UUID, error) {
	claimed := make([]uuid.UUID, 0, len(ids))
	if len(ids) == 0 {
		return claimed, nil
	}

	rows, err := r.db.WithContext(ctx).Raw(
		`UPDATE notifications SET push_sent_at = NOW()
		 WHERE id IN ? AND push_sent_at IS NULL
		 RETURNING id`, ids).Rows()
	if err != nil {
		return claimed, err
	}
	defer rows.Close()

	for rows.Next() {
		var id uuid.UUID
		if err := rows.Scan(&id); err != nil {
			return claimed, err
		}
		claimed = append(claimed, id)
	}
	return claimed, rows.Err()
}

// ReleasePush clears the claim for notifications that could not be delivered,
// so a later sign-in can retry them.
func (r *NotificationRepository) ReleasePush(ctx context.Context, ids []uuid.UUID) error {
	if len(ids) == 0 {
		return nil
	}
	return r.db.WithContext(ctx).Model(&models.Notification{}).
		Where("id IN ?", ids).
		Update("push_sent_at", nil).Error
}

// CountUnreadByUsers returns the unread notification count per user, used to
// set the launcher badge on each push of a broadcast.
func (r *NotificationRepository) CountUnreadByUsers(ctx context.Context, userIDs []uuid.UUID) (map[uuid.UUID]int, error) {
	counts := make(map[uuid.UUID]int, len(userIDs))
	if len(userIDs) == 0 {
		return counts, nil
	}

	type unreadRow struct {
		UserID uuid.UUID
		Count  int
	}
	var rows []unreadRow
	err := r.db.WithContext(ctx).Model(&models.Notification{}).
		Select("user_id, COUNT(*) AS count").
		Where("user_id IN ? AND is_read = ?", userIDs, false).
		Group("user_id").
		Scan(&rows).Error
	if err != nil {
		return counts, err
	}
	for _, row := range rows {
		counts[row.UserID] = row.Count
	}
	return counts, nil
}

func (r *NotificationRepository) FindByUserID(ctx context.Context, userID uuid.UUID) ([]models.Notification, error) {
	var notifs []models.Notification
	err := r.db.WithContext(ctx).
		Where("user_id = ?", userID).
		Order("created_at DESC").
		Limit(50).
		Find(&notifs).Error
	return notifs, err
}

func (r *NotificationRepository) MarkRead(ctx context.Context, notifID, userID uuid.UUID) error {
	return r.db.WithContext(ctx).Model(&models.Notification{}).
		Where("id = ? AND user_id = ?", notifID, userID).
		Update("is_read", true).Error
}

func (r *NotificationRepository) MarkAllRead(ctx context.Context, userID uuid.UUID) error {
	return r.db.WithContext(ctx).Model(&models.Notification{}).
		Where("user_id = ? AND is_read = ?", userID, false).
		Update("is_read", true).Error
}

func (r *NotificationRepository) CountUnread(ctx context.Context, userID uuid.UUID) (int64, error) {
	var count int64
	err := r.db.WithContext(ctx).Model(&models.Notification{}).
		Where("user_id = ? AND is_read = ?", userID, false).
		Count(&count).Error
	return count, err
}
