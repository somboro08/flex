package models

import (
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

type UserRole string
type IdentityStatus string

const (
	RoleVoyageur UserRole = "voyageur"
	RoleHote     UserRole = "hote"
	RoleAgent    UserRole = "agent"
)

const (
	IdentityNone     IdentityStatus = "none"
	IdentityPending  IdentityStatus = "pending"
	IdentityVerified IdentityStatus = "verified"
	IdentityRejected IdentityStatus = "rejected"
)

type User struct {
	ID        uuid.UUID `gorm:"type:uuid;primaryKey;default:uuid_generate_v4()" json:"id"`
	Nom       string    `gorm:"size:100;not null" json:"nom" binding:"required"`
	Prenom    string    `gorm:"size:100;not null" json:"prenom" binding:"required"`
	Telephone *string   `gorm:"size:20;uniqueIndex" json:"telephone,omitempty"`
	Email     *string   `gorm:"size:255;uniqueIndex" json:"email,omitempty"`
	// GoogleSub is the stable "sub" claim of the linked Google account. It is
	// never exposed to clients; GoogleLinked is the public projection.
	GoogleSub           *string        `gorm:"size:255;uniqueIndex" json:"-"`
	GoogleLinked        bool           `gorm:"-" json:"googleLinked"`
	PasswordHash        string         `gorm:"size:255" json:"-"`
	PhotoURL            *string        `gorm:"type:text" json:"photoUrl,omitempty"`
	Role                UserRole       `gorm:"type:user_role;default:voyageur" json:"role"`
	IsVerified          bool           `gorm:"default:false" json:"isVerified"`
	IsOnboarded         bool           `gorm:"default:false" json:"isOnboarded"`
	IsActive            bool           `gorm:"default:true" json:"-"`
	VerificationStatus  IdentityStatus `gorm:"type:identity_status;default:none" json:"verificationStatus"`
	IDCardURL           *string        `gorm:"type:text" json:"idCardUrl,omitempty"`
	BirthCertificateURL *string        `gorm:"type:text" json:"birthCertificateUrl,omitempty"`
	EmailVerifiedAt     *time.Time     `json:"emailVerifiedAt,omitempty"`
	PhoneVerifiedAt     *time.Time     `json:"phoneVerifiedAt,omitempty"`
	LastLoginAt         *time.Time     `json:"lastLoginAt,omitempty"`
	FailedLoginAttempts int            `gorm:"default:0" json:"-"`
	LockedUntil         *time.Time     `json:"-"`
	Favorites           StringArray    `gorm:"type:text[];default:'{}'" json:"favorites,omitempty"`
	CreatedAt           time.Time      `json:"createdAt"`
	UpdatedAt           time.Time      `json:"updatedAt"`
	DeletedAt           gorm.DeletedAt `gorm:"index" json:"-"`

	Listings []Listing `gorm:"foreignKey:HoteID" json:"listings,omitempty"`
	Bookings []Booking `gorm:"foreignKey:VoyageurID" json:"bookings,omitempty"`
}

func (User) TableName() string { return "users" }

func (u *User) BeforeCreate(tx *gorm.DB) error {
	if u.ID == uuid.Nil {
		u.ID = uuid.New()
	}
	return nil
}

// AfterFind keeps the public GoogleLinked flag in sync with the stored
// identifier, so every JSON response exposes a consistent state without
// leaking the Google subject itself.
func (u *User) AfterFind(tx *gorm.DB) error {
	u.GoogleLinked = u.GoogleSub != nil && *u.GoogleSub != ""
	return nil
}

// PublicUser is the projection returned when a user appears inside a public
// object (listing host, review author). It intentionally excludes e-mail,
// phone number, KYC documents, favorites, login metadata and other private
// fields.
type PublicUser struct {
	ID                 uuid.UUID      `json:"id"`
	Nom                string         `json:"nom"`
	Prenom             string         `json:"prenom"`
	PhotoURL           *string        `json:"photoUrl,omitempty"`
	Role               UserRole       `json:"role"`
	IsVerified         bool           `json:"isVerified"`
	VerificationStatus IdentityStatus `json:"verificationStatus"`
	IsOnboarded        bool           `json:"isOnboarded"`
	CreatedAt          time.Time      `json:"createdAt"`
}

// ContactUser is the projection used between participants of a booking,
// visit, rental or conversation. It adds the contact details needed to
// coordinate, but never exposes identity documents, favorites or session
// metadata.
type ContactUser struct {
	PublicUser
	Telephone *string `json:"telephone,omitempty"`
	Email     *string `json:"email,omitempty"`
}

func (u *User) PublicProfile() *PublicUser {
	if u == nil || u.ID == uuid.Nil {
		return nil
	}
	return &PublicUser{
		ID:                 u.ID,
		Nom:                u.Nom,
		Prenom:             u.Prenom,
		PhotoURL:           u.PhotoURL,
		Role:               u.Role,
		IsVerified:         u.IsVerified,
		VerificationStatus: u.VerificationStatus,
		IsOnboarded:        u.IsOnboarded,
		CreatedAt:          u.CreatedAt,
	}
}

func (u *User) ContactProfile() *ContactUser {
	public := u.PublicProfile()
	if public == nil {
		return nil
	}
	return &ContactUser{
		PublicUser: *public,
		Telephone:  u.Telephone,
		Email:      u.Email,
	}
}

func (u *User) IsLocked() bool {
	if u.LockedUntil == nil {
		return false
	}
	return time.Now().UTC().Before(*u.LockedUntil)
}

func (u *User) FullName() string {
	return u.Prenom + " " + u.Nom
}
