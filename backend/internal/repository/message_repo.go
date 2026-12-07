package repository

import (
	"context"
	"time"

	"github.com/google/uuid"
	"github.com/somboro08/flex-api/internal/models"
	"gorm.io/gorm"
)

// ConversationSummary is one row of the WhatsApp-style conversation list.
type ConversationSummary struct {
	OtherUserID     uuid.UUID  `json:"otherUserId"`
	OtherUserName   string     `json:"otherUserName"`
	OtherUserPhoto  *string    `json:"otherUserPhotoUrl,omitempty"`
	ListingID       *uuid.UUID `json:"listingId,omitempty"`
	ListingTitle    string     `json:"listingTitle,omitempty"`
	LastMessage     string     `json:"lastMessage"`
	LastMessageAt   time.Time  `json:"lastMessageAt"`
	LastMessageMine bool       `json:"lastMessageIsMine"`
	UnreadCount     int64      `json:"unreadCount"`
}

type MessageRepository struct {
	db *gorm.DB
}

func NewMessageRepository(db *gorm.DB) *MessageRepository {
	return &MessageRepository{db: db}
}

func (r *MessageRepository) Create(ctx context.Context, msg *models.Message) error {
	return r.db.WithContext(ctx).Create(msg).Error
}

func (r *MessageRepository) GetConversation(ctx context.Context, userID1, userID2 uuid.UUID) ([]models.Message, error) {
	var msgs []models.Message
	err := r.db.WithContext(ctx).
		Preload("Sender").
		Preload("Recipient").
		Where("(sender_id = ? AND recipient_id = ?) OR (sender_id = ? AND recipient_id = ?)", userID1, userID2, userID2, userID1).
		Order("created_at ASC").
		Find(&msgs).Error
	return msgs, err
}

func (r *MessageRepository) MarkAsRead(ctx context.Context, recipientID, senderID uuid.UUID) error {
	return r.db.WithContext(ctx).Model(&models.Message{}).
		Where("recipient_id = ? AND sender_id = ? AND is_read = ?", recipientID, senderID, false).
		Update("is_read", true).Error
}

// ListConversations returns the latest message of each peer, with the total
// number of unread messages received from that peer.
func (r *MessageRepository) ListConversations(ctx context.Context, userID uuid.UUID) ([]ConversationSummary, error) {
	const query = `
WITH conversation AS (
    SELECT
        CASE WHEN m.sender_id = ? THEN m.recipient_id ELSE m.sender_id END AS peer_id,
        m.sender_id,
        m.content,
        m.listing_id,
        m.created_at
    FROM messages m
    WHERE m.sender_id = ? OR m.recipient_id = ?
),
latest AS (
    SELECT DISTINCT ON (peer_id)
        peer_id, sender_id, content, listing_id, created_at
    FROM conversation
    ORDER BY peer_id, created_at DESC
),
unread AS (
    SELECT sender_id AS peer_id, COUNT(*) AS unread_count
    FROM messages
    WHERE recipient_id = ? AND is_read = FALSE
    GROUP BY sender_id
)
SELECT
    l.peer_id                                   AS other_user_id,
    TRIM(CONCAT(u.prenom, ' ', u.nom))          AS other_user_name,
    u.photo_url                                 AS other_user_photo,
    l.listing_id                                AS listing_id,
    COALESCE(li.titre, '')                      AS listing_title,
    l.content                                   AS last_message,
    l.created_at                                AS last_message_at,
    (l.sender_id = ?)                           AS last_message_mine,
    COALESCE(r.unread_count, 0)                 AS unread_count
FROM latest l
JOIN users u ON u.id = l.peer_id AND u.deleted_at IS NULL
LEFT JOIN listings li ON li.id = l.listing_id
LEFT JOIN unread r ON r.peer_id = l.peer_id
ORDER BY l.created_at DESC`

	var rows []ConversationSummary
	err := r.db.WithContext(ctx).Raw(query, userID, userID, userID, userID, userID).Scan(&rows).Error
	return rows, err
}

// CountUnread returns the total number of unread messages for a user.
func (r *MessageRepository) CountUnread(ctx context.Context, userID uuid.UUID) (int64, error) {
	var count int64
	err := r.db.WithContext(ctx).Model(&models.Message{}).
		Where("recipient_id = ? AND is_read = FALSE", userID).
		Count(&count).Error
	return count, err
}
