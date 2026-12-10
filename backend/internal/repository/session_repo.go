package repository

import (
	"context"
	"errors"
	"time"

	"github.com/google/uuid"
	"github.com/somboro08/flex-api/internal/models"
	"github.com/somboro08/flex-api/internal/security"
	"gorm.io/gorm"
)

type SessionRepository struct {
	db *gorm.DB
}

func NewSessionRepository(db *gorm.DB) *SessionRepository {
	return &SessionRepository{db: db}
}

func (r *SessionRepository) Create(ctx context.Context, session *models.Session) error {
	// Only a digest is persisted. The raw refresh token is returned to the
	// client once and never stored server-side.
	session.RefreshToken = security.HashToken(session.RefreshToken)
	return r.db.WithContext(ctx).Create(session).Error
}

func (r *SessionRepository) FindByRefreshToken(ctx context.Context, token string) (*models.Session, error) {
	hash := security.HashToken(token)

	var session models.Session
	err := r.db.WithContext(ctx).
		Where("refresh_token = ? AND is_revoked = false AND expires_at > ?", hash, time.Now().UTC()).
		First(&session).Error
	if err == nil {
		return &session, nil
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, err
	}

	// Legacy rows created before migration 013 stored the raw token. Accept
	// them once, then transparently upgrade the row to the hashed form.
	var legacy models.Session
	err = r.db.WithContext(ctx).
		Where("refresh_token = ? AND is_revoked = false AND expires_at > ?", token, time.Now().UTC()).
		First(&legacy).Error
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return nil, errors.New("session not found or expired")
		}
		return nil, err
	}

	if err := r.db.WithContext(ctx).Model(&models.Session{}).Where("id = ?", legacy.ID).
		UpdateColumn("refresh_token", hash).Error; err != nil {
		return nil, err
	}
	legacy.RefreshToken = hash
	return &legacy, nil
}

func (r *SessionRepository) Revoke(ctx context.Context, id uuid.UUID) error {
	now := time.Now().UTC()
	return r.db.WithContext(ctx).Model(&models.Session{}).Where("id = ?", id).
		Updates(map[string]interface{}{
			"is_revoked": true,
			"revoked_at": now,
		}).Error
}

func (r *SessionRepository) RevokeAllByUserID(ctx context.Context, userID uuid.UUID) error {
	now := time.Now().UTC()
	return r.db.WithContext(ctx).Model(&models.Session{}).Where("user_id = ? AND is_revoked = false", userID).
		Updates(map[string]interface{}{
			"is_revoked": true,
			"revoked_at": now,
		}).Error
}

func (r *SessionRepository) CleanupExpired(ctx context.Context) error {
	return r.db.WithContext(ctx).
		Where("expires_at < ? OR is_revoked = true", time.Now().UTC()).
		Delete(&models.Session{}).Error
}
