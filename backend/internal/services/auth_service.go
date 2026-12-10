package services

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"math/big"
	"os"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/rs/zerolog/log"
	"github.com/somboro08/flex-api/internal/config"
	"github.com/somboro08/flex-api/internal/models"
	"github.com/somboro08/flex-api/internal/repository"
	"github.com/somboro08/flex-api/pkg/jwt"
	"github.com/somboro08/flex-api/pkg/validator"
	"golang.org/x/crypto/bcrypt"
)

var (
	ErrInvalidCredentials = errors.New("identifiants invalides")
	ErrAccountLocked      = errors.New("compte temporairement verrouillé")
	ErrOTPExpired         = errors.New("code OTP expiré ou invalide")
	ErrOTPTooManyAttempts = errors.New("trop de tentatives OTP")
	ErrEmailAlreadyUsed   = errors.New("cet email est déjà utilisé")
	ErrPhoneAlreadyUsed   = errors.New("ce numéro est déjà utilisé")
	ErrWeakPassword       = errors.New("mot de passe trop faible")
	ErrTokenRefresh       = errors.New("impossible de rafraîchir le token")

	// Google account linking errors.
	ErrGoogleAlreadyLinked   = errors.New("un autre compte Google est déjà associé à ce compte Flex")
	ErrGoogleAccountConflict = errors.New("ce compte Google est déjà associé à un autre compte Flex")
	ErrGoogleEmailConflict   = errors.New("cette adresse e-mail est déjà utilisée par un autre compte Flex")
)

const (
	maxLoginAttempts    = 5
	lockDurationMinutes = 15
	otpLength           = 6
	otpExpiryMinutes    = 10
	maxOTPAttempts      = 5
)

type AuthService struct {
	userRepo       *repository.UserRepository
	sessionRepo    *repository.SessionRepository
	otpRepo        *repository.OTPRepository
	jwt            *jwt.JWTManager
	cfg            *config.Config
	validator      *validator.Validator
	emailSvc       *EmailService
	smsSvc         *SMSService
	googleVerifier *googleIDTokenVerifier
}

func NewAuthService(
	userRepo *repository.UserRepository,
	sessionRepo *repository.SessionRepository,
	otpRepo *repository.OTPRepository,
	jwt *jwt.JWTManager,
	cfg *config.Config,
	v *validator.Validator,
	emailSvc *EmailService,
	smsSvc *SMSService,
) *AuthService {
	return &AuthService{
		userRepo:       userRepo,
		sessionRepo:    sessionRepo,
		otpRepo:        otpRepo,
		jwt:            jwt,
		cfg:            cfg,
		validator:      v,
		emailSvc:       emailSvc,
		smsSvc:         smsSvc,
		googleVerifier: newGoogleIDTokenVerifier(cfg.Google.ClientID),
	}
}

type RegisterRequest struct {
	Nom       string          `json:"nom" binding:"required"`
	Prenom    string          `json:"prenom" binding:"required"`
	Telephone string          `json:"telephone" binding:"required"`
	Email     *string         `json:"email,omitempty"`
	Password  string          `json:"password" binding:"required"`
	Role      models.UserRole `json:"role"`
}

type LoginRequest struct {
	Telephone string `json:"telephone" binding:"required"`
	Password  string `json:"password" binding:"required"`
}

type AuthResponse struct {
	User      *models.User   `json:"user"`
	TokenPair *jwt.TokenPair `json:"tokens"`
}

func RoleFromString(role string) models.UserRole {
	switch role {
	case "hote":
		return models.RoleHote
	case "agent":
		return models.RoleAgent
	default:
		return models.RoleVoyageur
	}
}

// CanSelfRegisterRole returns true if a client may request this role at registration.
// The agent role is reserved: it cannot be self-assigned.
func CanSelfRegisterRole(role models.UserRole) bool {
	return role == models.RoleVoyageur || role == models.RoleHote
}

// ChangeRole upgrades an existing user (voyageur → hote) or switches between
// voyageur/hote. Agent role is never self-assignable.
func (s *AuthService) ChangeRole(ctx context.Context, userID uuid.UUID, role models.UserRole) (*models.User, error) {
	if !CanSelfRegisterRole(role) {
		return nil, errors.New("rôle invalide")
	}

	user, err := s.userRepo.FindByID(ctx, userID)
	if err != nil {
		return nil, err
	}

	if user.Role == role {
		return user, nil
	}

	if user.Role == models.RoleAgent {
		return nil, errors.New("un agent ne peut pas changer de rôle")
	}

	if err := s.userRepo.UpdateFields(ctx, userID, map[string]interface{}{
		"role":         role,
		"is_onboarded": true,
	}); err != nil {
		return nil, err
	}

	user.Role = role
	user.IsOnboarded = true
	return user, nil
}

func (s *AuthService) Register(ctx context.Context, req RegisterRequest, deviceInfo, ipAddress, userAgent string) (*AuthResponse, error) {
	if err := s.validator.Var(req.Nom, "name"); err != nil {
		return nil, fmt.Errorf("nom invalide: %w", err)
	}
	if err := s.validator.Var(req.Prenom, "name"); err != nil {
		return nil, fmt.Errorf("prenom invalide: %w", err)
	}
	if !validator.IsValidPhone(req.Telephone) {
		return nil, fmt.Errorf("numéro de téléphone invalide")
	}
	if req.Email != nil && *req.Email != "" && !validator.IsValidEmail(*req.Email) {
		return nil, fmt.Errorf("email invalide")
	}
	if errs := validator.IsStrongPassword(req.Password); len(errs) > 0 {
		return nil, fmt.Errorf("%v: %v", ErrWeakPassword, errs)
	}

	existingUser, err := s.userRepo.FindByTelephone(ctx, req.Telephone)
	if err == nil && existingUser != nil {
		return nil, ErrPhoneAlreadyUsed
	}
	if !errors.Is(err, repository.ErrUserNotFound) {
		return nil, err
	}

	if req.Email != nil && *req.Email != "" {
		existingEmail, err2 := s.userRepo.FindByEmail(ctx, *req.Email)
		if err2 == nil && existingEmail != nil {
			return nil, ErrEmailAlreadyUsed
		}
	}

	hashedPassword, err := bcrypt.GenerateFromPassword([]byte(req.Password), bcrypt.DefaultCost)
	if err != nil {
		return nil, fmt.Errorf("failed to hash password: %w", err)
	}

	if req.Role == "" {
		req.Role = models.RoleVoyageur
	}
	if !CanSelfRegisterRole(req.Role) {
		return nil, errors.New("rôle invalide")
	}

	user := &models.User{
		Nom:          req.Nom,
		Prenom:       req.Prenom,
		Telephone:    &req.Telephone,
		Email:        req.Email,
		PasswordHash: string(hashedPassword),
		Role:         req.Role,
		IsVerified:   false,
		IsOnboarded:  false,
		IsActive:     true,
	}

	if err := s.userRepo.Create(ctx, user); err != nil {
		return nil, fmt.Errorf("failed to create user: %w", err)
	}

	tokens, err := s.jwt.GenerateTokenPair(user.ID, string(user.Role))
	if err != nil {
		return nil, fmt.Errorf("failed to generate tokens: %w", err)
	}

	if err := s.saveSession(ctx, user.ID, tokens.RefreshToken, deviceInfo, ipAddress, userAgent); err != nil {
		log.Warn().Err(err).Msg("failed to save session after registration")
	}

	s.sendWelcomeEmail(user)

	return &AuthResponse{User: user, TokenPair: tokens}, nil
}

func (s *AuthService) Login(ctx context.Context, req LoginRequest, deviceInfo, ipAddress, userAgent string) (*AuthResponse, error) {
	user, err := s.userRepo.FindByTelephone(ctx, req.Telephone)
	if err != nil {
		if errors.Is(err, repository.ErrUserNotFound) {
			return nil, ErrInvalidCredentials
		}
		return nil, err
	}

	if !user.IsActive {
		return nil, ErrAccountLocked
	}

	if user.IsLocked() {
		return nil, ErrAccountLocked
	}

	if err := bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte(req.Password)); err != nil {
		_ = s.userRepo.IncrementLoginAttempts(ctx, user.ID)

		if user.FailedLoginAttempts+1 >= maxLoginAttempts {
			_ = s.userRepo.LockAccount(ctx, user.ID, lockDurationMinutes)
			return nil, ErrAccountLocked
		}

		return nil, ErrInvalidCredentials
	}

	_ = s.userRepo.ResetLoginAttempts(ctx, user.ID)

	tokens, err := s.jwt.GenerateTokenPair(user.ID, string(user.Role))
	if err != nil {
		return nil, fmt.Errorf("failed to generate tokens: %w", err)
	}

	if err := s.saveSession(ctx, user.ID, tokens.RefreshToken, deviceInfo, ipAddress, userAgent); err != nil {
		log.Warn().Err(err).Msg("failed to save session after login")
	}

	now := time.Now().UTC()
	_ = s.userRepo.UpdateFields(ctx, user.ID, map[string]interface{}{
		"last_login_at": &now,
	})

	user.LastLoginAt = &now

	return &AuthResponse{User: user, TokenPair: tokens}, nil
}

// LoginWithGoogle verifies a native Google ID token and issues a Flex session.
//
// Accounts are matched by the stable Google subject first, then by verified
// e-mail. An existing account whose e-mail matches the Google account is
// linked automatically: Google has already proven that the user owns that
// mailbox. Users whose Flex account uses another e-mail (or a phone number
// only) can attach Google from their profile via LinkGoogleAccount. First-time
// users get a passwordless account whose phone number can be completed later.
func (s *AuthService) LoginWithGoogle(ctx context.Context, idToken, deviceInfo, ipAddress, userAgent string) (*AuthResponse, error) {
	identity, err := s.googleVerifier.Verify(ctx, idToken)
	if err != nil {
		return nil, err
	}
	if !identity.EmailVerified {
		return nil, ErrGoogleEmailUnverified
	}

	email := strings.ToLower(strings.TrimSpace(identity.Email))
	sub := strings.TrimSpace(identity.Subject)
	if email == "" || sub == "" {
		return nil, ErrGoogleTokenInvalid
	}

	user, err := s.userRepo.FindByGoogleSub(ctx, sub)
	if err != nil {
		if !errors.Is(err, repository.ErrUserNotFound) {
			return nil, err
		}
		user, err = s.findOrCreateGoogleUser(ctx, identity, email, sub)
		if err != nil {
			return nil, err
		}
	}

	if !user.IsActive {
		return nil, ErrAccountLocked
	}

	now := time.Now().UTC()
	fields := map[string]interface{}{"last_login_at": &now}
	if user.PhotoURL == nil || *user.PhotoURL == "" {
		if identity.Picture != "" {
			photo := identity.Picture
			fields["photo_url"] = photo
			user.PhotoURL = &photo
		}
	}
	if user.EmailVerifiedAt == nil {
		fields["email_verified_at"] = &now
	}
	_ = s.userRepo.UpdateFields(ctx, user.ID, fields)
	user.LastLoginAt = &now
	user.GoogleLinked = true

	tokens, err := s.jwt.GenerateTokenPair(user.ID, string(user.Role))
	if err != nil {
		return nil, fmt.Errorf("failed to generate tokens: %w", err)
	}

	if err := s.saveSession(ctx, user.ID, tokens.RefreshToken, deviceInfo, ipAddress, userAgent); err != nil {
		log.Warn().Err(err).Msg("failed to save session after Google login")
	}

	return &AuthResponse{User: user, TokenPair: tokens}, nil
}

// findOrCreateGoogleUser resolves the Flex account behind a verified Google
// identity that is not linked yet. A matching e-mail is linked automatically;
// otherwise a new passwordless account is created.
func (s *AuthService) findOrCreateGoogleUser(ctx context.Context, identity *googleIdentity, email, sub string) (*models.User, error) {
	user, err := s.userRepo.FindByEmail(ctx, email)
	if err == nil {
		if user.GoogleSub != nil && *user.GoogleSub != "" && *user.GoogleSub != sub {
			return nil, ErrGoogleAccountConflict
		}
		if user.GoogleSub == nil || *user.GoogleSub == "" {
			if err := s.userRepo.UpdateFields(ctx, user.ID, map[string]interface{}{"google_sub": sub}); err != nil {
				return nil, fmt.Errorf("failed to link Google account: %w", err)
			}
			user.GoogleSub = &sub
		}
		user.GoogleLinked = true
		return user, nil
	}
	if !errors.Is(err, repository.ErrUserNotFound) {
		return nil, err
	}

	user, err = s.createGoogleUser(ctx, identity, email, sub)
	if err == nil {
		return user, nil
	}

	// A concurrent request may have created the same account between our
	// lookup and insert. Re-read by subject, then by e-mail, before giving up.
	if existing, findErr := s.userRepo.FindByGoogleSub(ctx, sub); findErr == nil {
		return existing, nil
	}
	if existing, findErr := s.userRepo.FindByEmail(ctx, email); findErr == nil {
		return existing, nil
	}
	return nil, err
}

// LinkGoogleAccount attaches a verified Google identity to an authenticated
// Flex account. It covers accounts that LoginWithGoogle cannot match by
// e-mail, typically accounts registered with a phone number only.
func (s *AuthService) LinkGoogleAccount(ctx context.Context, userID uuid.UUID, idToken string) (*models.User, error) {
	identity, err := s.googleVerifier.Verify(ctx, idToken)
	if err != nil {
		return nil, err
	}
	if !identity.EmailVerified {
		return nil, ErrGoogleEmailUnverified
	}

	email := strings.ToLower(strings.TrimSpace(identity.Email))
	sub := strings.TrimSpace(identity.Subject)
	if email == "" || sub == "" {
		return nil, ErrGoogleTokenInvalid
	}

	user, err := s.userRepo.FindByID(ctx, userID)
	if err != nil {
		return nil, err
	}

	if user.GoogleSub != nil && *user.GoogleSub != "" {
		if *user.GoogleSub == sub {
			// Already linked to this exact Google account: idempotent success.
			user.GoogleLinked = true
			return user, nil
		}
		return nil, ErrGoogleAlreadyLinked
	}

	// The Google account must not already belong to another Flex account.
	if other, err := s.userRepo.FindByGoogleSub(ctx, sub); err == nil {
		if other.ID != user.ID {
			return nil, ErrGoogleAccountConflict
		}
	} else if !errors.Is(err, repository.ErrUserNotFound) {
		return nil, err
	}

	// The Google e-mail must not already belong to another Flex account.
	if other, err := s.userRepo.FindByEmail(ctx, email); err == nil {
		if other.ID != user.ID {
			return nil, ErrGoogleEmailConflict
		}
	} else if !errors.Is(err, repository.ErrUserNotFound) {
		return nil, err
	}

	fields := map[string]interface{}{"google_sub": sub}
	if user.Email == nil || strings.TrimSpace(*user.Email) == "" {
		fields["email"] = email
		user.Email = &email
	}
	if user.EmailVerifiedAt == nil {
		now := time.Now().UTC()
		fields["email_verified_at"] = &now
		user.EmailVerifiedAt = &now
	}
	if user.PhotoURL == nil || *user.PhotoURL == "" {
		if identity.Picture != "" {
			photo := identity.Picture
			fields["photo_url"] = photo
			user.PhotoURL = &photo
		}
	}

	if err := s.userRepo.UpdateFields(ctx, user.ID, fields); err != nil {
		return nil, fmt.Errorf("failed to link Google account: %w", err)
	}
	user.GoogleSub = &sub
	user.GoogleLinked = true
	return user, nil
}

func (s *AuthService) createGoogleUser(ctx context.Context, identity *googleIdentity, email, sub string) (*models.User, error) {
	prenom, nom := googleDisplayNames(identity)
	now := time.Now().UTC()

	user := &models.User{
		Nom:             nom,
		Prenom:          prenom,
		Email:           &email,
		GoogleSub:       &sub,
		GoogleLinked:    true,
		PasswordHash:    "",
		Role:            models.RoleVoyageur,
		IsVerified:      false,
		IsOnboarded:     false,
		IsActive:        true,
		EmailVerifiedAt: &now,
	}
	if identity.Picture != "" {
		photo := identity.Picture
		user.PhotoURL = &photo
	}

	if err := s.userRepo.Create(ctx, user); err != nil {
		return nil, fmt.Errorf("failed to create Google user: %w", err)
	}
	s.sendWelcomeEmail(user)
	return user, nil
}

func googleDisplayNames(identity *googleIdentity) (prenom, nom string) {
	prenom = strings.TrimSpace(identity.GivenName)
	nom = strings.TrimSpace(identity.FamilyName)

	if prenom == "" || nom == "" {
		parts := strings.Fields(identity.Name)
		if len(parts) > 0 {
			if prenom == "" {
				prenom = parts[0]
			}
			if nom == "" && len(parts) > 1 {
				nom = strings.Join(parts[1:], " ")
			}
		}
	}

	if prenom == "" {
		prenom = "Utilisateur"
	}
	if nom == "" {
		nom = "Flex"
	}

	return truncateRunes(prenom, 100), truncateRunes(nom, 100)
}

func truncateRunes(value string, max int) string {
	runes := []rune(value)
	if len(runes) <= max {
		return value
	}
	return string(runes[:max])
}

func (s *AuthService) RefreshToken(ctx context.Context, refreshToken string, deviceInfo, ipAddress, userAgent string) (*AuthResponse, error) {
	claims, err := s.jwt.ValidateRefreshToken(refreshToken)
	if err != nil {
		return nil, ErrTokenRefresh
	}

	session, err := s.sessionRepo.FindByRefreshToken(ctx, refreshToken)
	if err != nil {
		return nil, ErrTokenRefresh
	}

	_ = s.sessionRepo.Revoke(ctx, session.ID)

	user, err := s.userRepo.FindByID(ctx, claims.UserID)
	if err != nil {
		return nil, err
	}

	if !user.IsActive {
		return nil, ErrAccountLocked
	}

	tokens, err := s.jwt.GenerateTokenPair(user.ID, string(user.Role))
	if err != nil {
		return nil, fmt.Errorf("failed to generate tokens: %w", err)
	}

	if err := s.saveSession(ctx, user.ID, tokens.RefreshToken, deviceInfo, ipAddress, userAgent); err != nil {
		log.Warn().Err(err).Msg("failed to save session after token refresh")
	}

	return &AuthResponse{User: user, TokenPair: tokens}, nil
}

func (s *AuthService) Logout(ctx context.Context, userID uuid.UUID, refreshToken string) error {
	session, err := s.sessionRepo.FindByRefreshToken(ctx, refreshToken)
	if err != nil {
		return nil
	}
	return s.sessionRepo.Revoke(ctx, session.ID)
}

func (s *AuthService) LogoutAll(ctx context.Context, userID uuid.UUID) error {
	return s.sessionRepo.RevokeAllByUserID(ctx, userID)
}

func (s *AuthService) SendOTP(ctx context.Context, identifier, purpose string) (string, error) {
	identifier = strings.TrimSpace(identifier)
	if identifier == "" {
		return "", errors.New("identifiant requis")
	}

	phone, email, found := s.otpDestinations(ctx, identifier)

	// Password reset must never reveal whether an account exists, and must
	// never send a code to an arbitrary number/address. If nothing matches,
	// return the normal success response without creating a code.
	if purpose == "password_reset" && !found {
		log.Info().Str("purpose", purpose).Msg("password reset requested for unknown account (ignored)")
		return "", nil
	}
	if !found {
		// Generic verification still works before an account exists.
		if strings.Contains(identifier, "@") {
			email = identifier
		} else {
			phone = identifier
		}
	}

	code, err := generateOTP(otpLength)
	if err != nil {
		return "", fmt.Errorf("failed to generate OTP: %w", err)
	}

	identifiers := make([]string, 0, 2)
	if phone != "" {
		identifiers = append(identifiers, phone)
	}
	if email != "" && !strings.EqualFold(email, phone) {
		identifiers = append(identifiers, email)
	}

	otpIDs := make([]uuid.UUID, 0, len(identifiers))
	for _, id := range identifiers {
		_ = s.otpRepo.InvalidatePrevious(ctx, id, purpose)
		otp := &models.OTPCode{
			Identifier:  id,
			Code:        code,
			Purpose:     purpose,
			MaxAttempts: maxOTPAttempts,
			ExpiresAt:   time.Now().UTC().Add(otpExpiryMinutes * time.Minute),
		}
		if err := s.otpRepo.Create(ctx, otp); err != nil {
			for _, created := range otpIDs {
				_ = s.otpRepo.MarkUsed(ctx, created)
			}
			return "", fmt.Errorf("failed to save OTP: %w", err)
		}
		otpIDs = append(otpIDs, otp.ID)
	}

	// The user asked for the reset code to arrive both by SMS and by e-mail
	// whenever the account has both. Delivery succeeds as soon as one channel
	// works, so a temporary SMS outage never blocks an e-mail reset.
	if err := s.deliverOTP(phone, email, purpose, code); err != nil {
		for _, id := range otpIDs {
			_ = s.otpRepo.MarkUsed(ctx, id)
		}
		log.Error().Err(err).Str("identifier", identifier).Str("purpose", purpose).
			Msg("OTP delivery failed")
		return "", err
	}

	return code, nil
}

// otpDestinations resolves every channel available for the identifier. The
// bool reports whether an existing account matched, which lets password reset
// stay silent for unknown accounts.
func (s *AuthService) otpDestinations(ctx context.Context, identifier string) (phone, email string, found bool) {
	var (
		user *models.User
		err  error
	)
	if strings.Contains(identifier, "@") {
		email = strings.ToLower(identifier)
		user, err = s.userRepo.FindByEmail(ctx, identifier)
	} else {
		phone = identifier
		user, err = s.userRepo.FindByTelephone(ctx, identifier)
	}
	if err != nil || user == nil {
		return phone, email, false
	}
	if user.Telephone != nil && strings.TrimSpace(*user.Telephone) != "" {
		phone = strings.TrimSpace(*user.Telephone)
	}
	if user.Email != nil && strings.TrimSpace(*user.Email) != "" {
		email = strings.ToLower(strings.TrimSpace(*user.Email))
	}
	return phone, email, true
}

// deliverOTP sends the code through every configured channel. The underlying
// services log the code and return nil in development when no provider is
// configured, so local testing keeps working.
func (s *AuthService) deliverOTP(phone, email, purpose, code string) error {
	delivered := false
	var failures []string

	if phone != "" {
		var err error
		if purpose == "password_reset" {
			err = s.smsSvc.SendPasswordResetOTP(phone, code)
		} else {
			err = s.smsSvc.SendOTP(phone, code)
		}
		if err != nil {
			failures = append(failures, "sms: "+err.Error())
		} else {
			delivered = true
		}
	}

	if email != "" {
		if err := s.emailSvc.SendOTPEmail(email, code, purpose); err != nil {
			failures = append(failures, "email: "+err.Error())
		} else {
			delivered = true
		}
	}

	if delivered {
		return nil
	}
	if len(failures) == 0 {
		return errors.New("aucun canal OTP configuré")
	}
	return fmt.Errorf("échec de l'envoi OTP (%s)", strings.Join(failures, "; "))
}

func (s *AuthService) VerifyOTP(ctx context.Context, identifier, code, purpose string) error {
	otp, err := s.otpRepo.FindValid(ctx, identifier, code, purpose)
	if err != nil {
		return ErrOTPExpired
	}

	if otp.HasExceededAttempts() {
		return ErrOTPTooManyAttempts
	}

	if otp.IsExpired() {
		_ = s.otpRepo.IncrementAttempts(ctx, otp.ID)
		return ErrOTPExpired
	}

	_ = s.otpRepo.MarkUsed(ctx, otp.ID)
	return nil
}

func (s *AuthService) ChangePassword(ctx context.Context, userID uuid.UUID, oldPassword, newPassword string) error {
	user, err := s.userRepo.FindByID(ctx, userID)
	if err != nil {
		return err
	}

	if err := bcrypt.CompareHashAndPassword([]byte(user.PasswordHash), []byte(oldPassword)); err != nil {
		return ErrInvalidCredentials
	}

	if errs := validator.IsStrongPassword(newPassword); len(errs) > 0 {
		return fmt.Errorf("%v: %v", ErrWeakPassword, errs)
	}

	hashedPassword, err := bcrypt.GenerateFromPassword([]byte(newPassword), bcrypt.DefaultCost)
	if err != nil {
		return fmt.Errorf("failed to hash password: %w", err)
	}

	if err := s.userRepo.UpdateFields(ctx, userID, map[string]interface{}{
		"password_hash": string(hashedPassword),
	}); err != nil {
		return err
	}

	s.revokeSessions(ctx, userID)
	return nil
}

// ResetPassword consumes a password-reset OTP and sets a new password.
// The identifier is either a phone number or an e-mail address, matching the
// channel the code was sent to.
func (s *AuthService) ResetPassword(ctx context.Context, identifier, otpCode, newPassword string) error {
	identifier = strings.TrimSpace(identifier)
	if strings.Contains(identifier, "@") {
		identifier = strings.ToLower(identifier)
	}

	var (
		user *models.User
		err  error
	)
	if strings.Contains(identifier, "@") {
		user, err = s.userRepo.FindByEmail(ctx, identifier)
	} else {
		user, err = s.userRepo.FindByTelephone(ctx, identifier)
	}
	if err != nil || user == nil {
		return repository.ErrUserNotFound
	}

	if err := s.VerifyOTP(ctx, identifier, otpCode, "password_reset"); err != nil {
		return err
	}

	if errs := validator.IsStrongPassword(newPassword); len(errs) > 0 {
		return fmt.Errorf("%v: %v", ErrWeakPassword, errs)
	}

	hashedPassword, err := bcrypt.GenerateFromPassword([]byte(newPassword), bcrypt.DefaultCost)
	if err != nil {
		return fmt.Errorf("failed to hash password: %w", err)
	}

	if err := s.userRepo.UpdateFields(ctx, user.ID, map[string]interface{}{
		"password_hash": string(hashedPassword),
	}); err != nil {
		return err
	}

	// Burn every pending reset code for this account: the same code was sent
	// through both SMS and e-mail, so both rows must become unusable.
	s.invalidatePasswordResetOTPs(ctx, user)
	s.revokeSessions(ctx, user.ID)
	return nil
}

// invalidatePasswordResetOTPs consumes any code still pending for the phone or
// e-mail of the account after a successful reset.
func (s *AuthService) invalidatePasswordResetOTPs(ctx context.Context, user *models.User) {
	if user == nil {
		return
	}
	if user.Telephone != nil && strings.TrimSpace(*user.Telephone) != "" {
		_ = s.otpRepo.InvalidatePrevious(ctx, strings.TrimSpace(*user.Telephone), "password_reset")
	}
	if user.Email != nil && strings.TrimSpace(*user.Email) != "" {
		_ = s.otpRepo.InvalidatePrevious(ctx, strings.ToLower(strings.TrimSpace(*user.Email)), "password_reset")
	}
}

// revokeSessions invalidates every refresh token/session for the user.
// Called after a password change or reset so stolen tokens stop working.
func (s *AuthService) revokeSessions(ctx context.Context, userID uuid.UUID) {
	if err := s.sessionRepo.RevokeAllByUserID(ctx, userID); err != nil {
		log.Warn().Err(err).Str("user_id", userID.String()).
			Msg("failed to revoke sessions after password change")
	}
}

func (s *AuthService) GetProfile(ctx context.Context, userID uuid.UUID) (*models.User, error) {
	return s.userRepo.FindByID(ctx, userID)
}

// sendWelcomeEmail congratulates a newly registered user when they provided an
// e-mail address. It runs in the background so a slow provider never delays
// registration or Google sign-in.
func (s *AuthService) sendWelcomeEmail(user *models.User) {
	if s == nil || s.emailSvc == nil || user == nil || user.Email == nil {
		return
	}
	to := strings.TrimSpace(*user.Email)
	if to == "" {
		return
	}
	prenom := strings.TrimSpace(user.Prenom)
	if prenom == "" {
		prenom = "cher utilisateur"
	}
	go func() {
		if err := s.emailSvc.SendWelcomeEmail(to, prenom); err != nil {
			log.Warn().Err(err).Str("user_id", user.ID.String()).Msg("welcome email delivery failed")
		}
	}()
}

func (s *AuthService) saveSession(ctx context.Context, userID uuid.UUID, refreshToken, deviceInfo, ipAddress, userAgent string) error {
	session := &models.Session{
		UserID:       userID,
		RefreshToken: refreshToken,
		DeviceInfo:   &deviceInfo,
		IPAddress:    &ipAddress,
		UserAgent:    &userAgent,
		ExpiresAt:    time.Now().UTC().Add(s.jwt.RefreshTokenExpiry()),
	}
	return s.sessionRepo.Create(ctx, session)
}

func generateOTP(length int) (string, error) {
	code := ""
	for i := 0; i < length; i++ {
		n, err := rand.Int(rand.Reader, big.NewInt(10))
		if err != nil {
			return "", err
		}
		code += fmt.Sprintf("%d", n.Int64())
	}
	return code, nil
}

func (s *AuthService) UpdateProfile(ctx context.Context, userID uuid.UUID, fields map[string]interface{}) error {
	return s.userRepo.UpdateFields(ctx, userID, fields)
}

// IsDevelopment returns true when the server runs outside production.
//
// Checking ENVIRONMENT alone is not safe on managed platforms: Render (and
// similar hosts) fall back to "development" when the variable is missing,
// which used to leak OTP codes in API responses. Treat hosted deployments as
// production unless the environment is explicitly configured.
func (s *AuthService) IsDevelopment() bool {
	if s.cfg.IsProduction() {
		return false
	}
	if os.Getenv("RENDER") != "" || os.Getenv("RENDER_SERVICE_ID") != "" {
		log.Warn().Msg("ENVIRONMENT is not set to production on Render; OTP codes are hidden from responses")
		return false
	}
	return true
}
