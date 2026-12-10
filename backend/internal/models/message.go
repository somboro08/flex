package models

import (
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

type Message struct {
	ID          uuid.UUID  `gorm:"type:uuid;primaryKey;default:uuid_generate_v4()" json:"id"`
	SenderID    uuid.UUID  `gorm:"type:uuid;not null;index" json:"senderId"`
	RecipientID uuid.UUID  `gorm:"type:uuid;not null;index" json:"recipientId"`
	ListingID   *uuid.UUID `gorm:"type:uuid;index" json:"listingId,omitempty"`
	Content     string     `gorm:"type:text;not null" json:"content"`
	IsRead      bool       `gorm:"default:false" json:"isRead"`
	CreatedAt   time.Time  `json:"createdAt"`

	Sender    *User    `gorm:"foreignKey:SenderID" json:"-"`
	Recipient *User    `gorm:"foreignKey:RecipientID" json:"-"`
	Listing   *Listing `gorm:"foreignKey:ListingID" json:"listing,omitempty"`

	SenderPublic    *ContactUser `gorm:"-" json:"sender,omitempty"`
	RecipientPublic *ContactUser `gorm:"-" json:"recipient,omitempty"`
}

func (Message) TableName() string { return "messages" }

func (m *Message) AfterFind(tx *gorm.DB) error {
	if m.Sender != nil {
		m.SenderPublic = m.Sender.ContactProfile()
	}
	if m.Recipient != nil {
		m.RecipientPublic = m.Recipient.ContactProfile()
	}
	return nil
}
