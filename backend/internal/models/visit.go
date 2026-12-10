package models

import (
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

type VisitStatus string

const (
	VisitPending   VisitStatus = "pending"
	VisitConfirmed VisitStatus = "confirmed"
	VisitCompleted VisitStatus = "completed"
	VisitCancelled VisitStatus = "cancelled"
)

type Visit struct {
	ID         uuid.UUID   `gorm:"type:uuid;primaryKey;default:uuid_generate_v4()" json:"id"`
	ListingID  uuid.UUID   `gorm:"type:uuid;not null;index" json:"listingId" binding:"required"`
	VoyageurID uuid.UUID   `gorm:"type:uuid;not null;index" json:"voyageurId"`
	HoteID     uuid.UUID   `gorm:"type:uuid;not null;index" json:"hoteId"`
	DateVisite time.Time   `gorm:"type:date;not null" json:"dateVisite" binding:"required"`
	TimeSlot   string      `gorm:"size:50;not null" json:"timeSlot" binding:"required"`
	Message    string      `gorm:"type:text" json:"message"`
	Status     VisitStatus `gorm:"type:visit_status;default:pending" json:"status"`
	CreatedAt  time.Time   `json:"createdAt"`
	UpdatedAt  time.Time   `json:"updatedAt"`

	Listing  *Listing `gorm:"foreignKey:ListingID" json:"listing,omitempty"`
	Voyageur *User    `gorm:"foreignKey:VoyageurID" json:"-"`
	Hote     *User    `gorm:"foreignKey:HoteID" json:"-"`

	VoyageurPublic *ContactUser `gorm:"-" json:"voyageur,omitempty"`
	HotePublic     *ContactUser `gorm:"-" json:"hote,omitempty"`
}

func (Visit) TableName() string { return "visits" }

func (v *Visit) AfterFind(tx *gorm.DB) error {
	if v.Voyageur != nil {
		v.VoyageurPublic = v.Voyageur.ContactProfile()
	}
	if v.Hote != nil {
		v.HotePublic = v.Hote.ContactProfile()
	}
	return nil
}
