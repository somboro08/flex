package repository

import (
	"context"

	"github.com/google/uuid"
	"github.com/somboro08/flex-api/internal/models"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

type AppContentRepository struct {
	db *gorm.DB
}

func NewAppContentRepository(db *gorm.DB) *AppContentRepository {
	return &AppContentRepository{db: db}
}

func (r *AppContentRepository) ListMessages(ctx context.Context) ([]models.AppMessage, error) {
	var messages []models.AppMessage
	err := r.db.WithContext(ctx).
		Order("priority DESC, created_at DESC").
		Find(&messages).Error
	return messages, err
}

// ListActiveMessages returns published content matching the viewer audience.
func (r *AppContentRepository) ListActiveMessages(ctx context.Context, audience string) ([]models.AppMessage, error) {
	var messages []models.AppMessage
	err := r.db.WithContext(ctx).
		Where("is_active = TRUE").
		Where("(starts_at IS NULL OR starts_at <= NOW())").
		Where("(ends_at IS NULL OR ends_at >= NOW())").
		Where("audience IN ('all', ?)", audience).
		Order("priority DESC, created_at DESC").
		Find(&messages).Error
	return messages, err
}

func (r *AppContentRepository) CreateMessage(ctx context.Context, message *models.AppMessage) error {
	return r.db.WithContext(ctx).Create(message).Error
}

func (r *AppContentRepository) UpdateMessage(ctx context.Context, id uuid.UUID, fields map[string]interface{}) error {
	return r.db.WithContext(ctx).Model(&models.AppMessage{}).
		Where("id = ?", id).
		Updates(fields).Error
}

func (r *AppContentRepository) DeleteMessage(ctx context.Context, id uuid.UUID) error {
	return r.db.WithContext(ctx).
		Delete(&models.AppMessage{}, "id = ?", id).Error
}

func (r *AppContentRepository) GetSetting(ctx context.Context, key string) (*models.AppSetting, error) {
	var setting models.AppSetting
	err := r.db.WithContext(ctx).Where("key = ?", key).First(&setting).Error
	if err != nil {
		return nil, err
	}
	return &setting, nil
}

func (r *AppContentRepository) UpsertSetting(ctx context.Context, key, value string) error {
	setting := &models.AppSetting{Key: key, Value: value}
	return r.db.WithContext(ctx).Clauses(clause.OnConflict{
		Columns:   []clause.Column{{Name: "key"}},
		DoUpdates: clause.AssignmentColumns([]string{"value", "updated_at"}),
	}).Create(setting).Error
}
