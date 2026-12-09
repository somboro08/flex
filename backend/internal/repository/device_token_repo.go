package repository

import (
	"context"
	"time"

	"github.com/google/uuid"
	"github.com/somboro08/flex-api/internal/models"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

type DeviceTokenRepository struct {
	db *gorm.DB
}

func NewDeviceTokenRepository(db *gorm.DB) *DeviceTokenRepository {
	return &DeviceTokenRepository{db: db}
}

// Upsert records a device token for a user. If the same token already exists
// (e.g. the app was reinstalled or the account changed on the device) it is
// re-assigned to the current user instead of duplicated.
func (r *DeviceTokenRepository) Upsert(ctx context.Context, token *models.DeviceToken) error {
	return r.db.WithContext(ctx).Clauses(clause.OnConflict{
		Columns: []clause.Column{{Name: "token"}},
		DoUpdates: clause.Assignments(map[string]interface{}{
			"user_id":    token.UserID,
			"platform":   token.Platform,
			"updated_at": time.Now(),
		}),
	}).Create(token).Error
}

func (r *DeviceTokenRepository) FindByUserID(ctx context.Context, userID uuid.UUID) ([]models.DeviceToken, error) {
	var tokens []models.DeviceToken
	err := r.db.WithContext(ctx).
		Where("user_id = ?", userID).
		Find(&tokens).Error
	return tokens, err
}

// FindByUserIDs returns every device token belonging to the given users in a
// single query. Used for admin broadcasts.
func (r *DeviceTokenRepository) FindByUserIDs(ctx context.Context, userIDs []uuid.UUID) ([]models.DeviceToken, error) {
	tokens := make([]models.DeviceToken, 0)
	if len(userIDs) == 0 {
		return tokens, nil
	}
	err := r.db.WithContext(ctx).
		Where("user_id IN ?", userIDs).
		Find(&tokens).Error
	return tokens, err
}

func (r *DeviceTokenRepository) DeleteByID(ctx context.Context, id uuid.UUID) error {
	return r.db.WithContext(ctx).
		Where("id = ?", id).
		Delete(&models.DeviceToken{}).Error
}

func (r *DeviceTokenRepository) DeleteByTokenAndUser(ctx context.Context, token string, userID uuid.UUID) error {
	return r.db.WithContext(ctx).
		Where("token = ? AND user_id = ?", token, userID).
		Delete(&models.DeviceToken{}).Error
}
