package models

import (
	"time"

	"github.com/google/uuid"
)

// AppMessage is an in-app communication displayed as a modal, a bottom sheet
// or a card on the home screen. Content is managed from the admin panel.
type AppMessage struct {
	ID        uuid.UUID  `gorm:"type:uuid;primaryKey;default:uuid_generate_v4()" json:"id"`
	Kind      string     `gorm:"size:20;not null" json:"kind"`
	Title     string     `gorm:"size:255;not null" json:"title"`
	Body      string     `gorm:"type:text;not null" json:"body"`
	ImageURL  *string    `gorm:"type:text" json:"imageUrl,omitempty"`
	CTALabel  *string    `gorm:"size:100" json:"ctaLabel,omitempty"`
	CTARoute  *string    `gorm:"type:text" json:"ctaRoute,omitempty"`
	Audience  string     `gorm:"size:20;not null;default:all" json:"audience"`
	IsActive  bool       `gorm:"not null;default:true" json:"isActive"`
	StartsAt  *time.Time `json:"startsAt,omitempty"`
	EndsAt    *time.Time `json:"endsAt,omitempty"`
	Priority  int        `gorm:"not null;default:0" json:"priority"`
	CreatedAt time.Time  `json:"createdAt"`
	UpdatedAt time.Time  `json:"updatedAt"`
}

func (AppMessage) TableName() string { return "app_messages" }

// AppSetting stores a JSON configuration blob (e.g. the app control state).
type AppSetting struct {
	Key       string    `gorm:"size:100;primaryKey" json:"key"`
	Value     string    `gorm:"type:jsonb;not null" json:"value"`
	UpdatedAt time.Time `json:"updatedAt"`
}

func (AppSetting) TableName() string { return "app_settings" }

// AppControl is the JSON stored under the "app_control" setting.
type AppControl struct {
	Blocked     bool   `json:"blocked"`
	ForceUpdate bool   `json:"forceUpdate"`
	MinVersion  string `json:"minVersion"`
	Title       string `json:"title"`
	Message     string `json:"message"`
	StoreURL    string `json:"storeUrl"`
}
