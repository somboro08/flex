package handlers

import (
	"encoding/json"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/somboro08/flex-api/internal/middleware"
	"github.com/somboro08/flex-api/internal/models"
	"github.com/somboro08/flex-api/internal/repository"
	"github.com/somboro08/flex-api/internal/services"
	"github.com/somboro08/flex-api/pkg/response"
)

const appControlKey = "app_control"

type AppContentHandler struct {
	repo  *repository.AppContentRepository
	email *services.EmailService
}

func NewAppContentHandler(repo *repository.AppContentRepository, email *services.EmailService) *AppContentHandler {
	return &AppContentHandler{repo: repo, email: email}
}

// GetConfig is public and returns the remote control state plus the in-app
// messages that match the viewer (guest or signed in).
func (h *AppContentHandler) GetConfig(c *gin.Context) {
	audience := "guests"
	if _, ok := middleware.GetUserID(c); ok {
		audience = "authenticated"
	}

	control := h.control(c)
	messages, err := h.repo.ListActiveMessages(c.Request.Context(), audience)
	if err != nil {
		response.InternalError(c, "Erreur lors de la récupération de la configuration")
		return
	}

	response.OK(c, "Configuration de l'application", gin.H{
		"control":  control,
		"messages": messages,
	})
}

// EmailStatus reports which transactional email provider is active without
// exposing credentials. Useful to confirm the Render environment variables.
func (h *AppContentHandler) EmailStatus(c *gin.Context) {
	status := gin.H{
		"provider":         "none",
		"resendConfigured": false,
		"smtpConfigured":   false,
		"from":             "",
	}
	if h.email != nil {
		resend := h.email.ResendConfigured()
		smtp := h.email.SMTPConfigured()
		provider := "none"
		if resend {
			provider = "resend"
		} else if smtp {
			provider = "smtp"
		}
		status = gin.H{
			"provider":         provider,
			"resendConfigured": resend,
			"smtpConfigured":   smtp,
			"from":             h.email.FromAddress(),
		}
	}
	response.OK(c, "Statut email", status)
}

// ---- Admin: in-app messages -------------------------------------------

func (h *AppContentHandler) ListMessages(c *gin.Context) {
	messages, err := h.repo.ListMessages(c.Request.Context())
	if err != nil {
		response.InternalError(c, "Erreur lors de la récupération des messages")
		return
	}
	response.OK(c, "Messages de l'application", messages)
}

type appMessageInput struct {
	Kind     string     `json:"kind"`
	Title    string     `json:"title"`
	Body     string     `json:"body"`
	ImageURL *string    `json:"imageUrl"`
	CTALabel *string    `json:"ctaLabel"`
	CTARoute *string    `json:"ctaRoute"`
	Audience string     `json:"audience"`
	IsActive *bool      `json:"isActive"`
	StartsAt *time.Time `json:"startsAt"`
	EndsAt   *time.Time `json:"endsAt"`
	Priority *int       `json:"priority"`
}

func validMessageKind(kind string) bool {
	switch kind {
	case "modal", "bottomsheet", "card":
		return true
	default:
		return false
	}
}

func validAudience(audience string) bool {
	switch audience {
	case "all", "guests", "authenticated":
		return true
	default:
		return false
	}
}

func (h *AppContentHandler) CreateMessage(c *gin.Context) {
	var input appMessageInput
	if err := c.ShouldBindJSON(&input); err != nil {
		response.BadRequest(c, "Données invalides: "+err.Error())
		return
	}
	input.Kind = strings.TrimSpace(input.Kind)
	input.Title = strings.TrimSpace(input.Title)
	input.Body = strings.TrimSpace(input.Body)
	if !validMessageKind(input.Kind) {
		response.BadRequest(c, "Type de message invalide")
		return
	}
	if input.Title == "" || input.Body == "" {
		response.BadRequest(c, "Le titre et le contenu sont obligatoires")
		return
	}
	if input.Audience == "" {
		input.Audience = "all"
	}
	if !validAudience(input.Audience) {
		response.BadRequest(c, "Audience invalide")
		return
	}

	message := &models.AppMessage{
		ID:       uuid.New(),
		Kind:     input.Kind,
		Title:    input.Title,
		Body:     input.Body,
		ImageURL: input.ImageURL,
		CTALabel: input.CTALabel,
		CTARoute: input.CTARoute,
		Audience: input.Audience,
		IsActive: true,
		StartsAt: input.StartsAt,
		EndsAt:   input.EndsAt,
	}
	if input.Priority != nil {
		message.Priority = *input.Priority
	}
	if input.IsActive != nil {
		message.IsActive = *input.IsActive
	}

	if err := h.repo.CreateMessage(c.Request.Context(), message); err != nil {
		response.InternalError(c, "Erreur lors de la création du message")
		return
	}
	response.Created(c, "Message créé", message)
}

func (h *AppContentHandler) UpdateMessage(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		response.BadRequest(c, "ID de message invalide")
		return
	}

	var input appMessageInput
	if err := c.ShouldBindJSON(&input); err != nil {
		response.BadRequest(c, "Données invalides: "+err.Error())
		return
	}

	fields := map[string]interface{}{"updated_at": time.Now()}
	if input.Kind != "" {
		if !validMessageKind(input.Kind) {
			response.BadRequest(c, "Type de message invalide")
			return
		}
		fields["kind"] = input.Kind
	}
	if input.Title != "" {
		fields["title"] = strings.TrimSpace(input.Title)
	}
	if input.Body != "" {
		fields["body"] = strings.TrimSpace(input.Body)
	}
	if input.Audience != "" {
		if !validAudience(input.Audience) {
			response.BadRequest(c, "Audience invalide")
			return
		}
		fields["audience"] = input.Audience
	}
	if input.CTALabel != nil {
		fields["cta_label"] = input.CTALabel
	}
	if input.CTARoute != nil {
		fields["cta_route"] = input.CTARoute
	}
	if input.ImageURL != nil {
		fields["image_url"] = input.ImageURL
	}
	if input.IsActive != nil {
		fields["is_active"] = *input.IsActive
	}
	if input.StartsAt != nil {
		fields["starts_at"] = input.StartsAt
	}
	if input.EndsAt != nil {
		fields["ends_at"] = input.EndsAt
	}
	if input.Priority != nil {
		fields["priority"] = *input.Priority
	}

	if err := h.repo.UpdateMessage(c.Request.Context(), id, fields); err != nil {
		response.InternalError(c, "Erreur lors de la mise à jour du message")
		return
	}
	response.OK(c, "Message mis à jour", nil)
}

func (h *AppContentHandler) DeleteMessage(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		response.BadRequest(c, "ID de message invalide")
		return
	}
	if err := h.repo.DeleteMessage(c.Request.Context(), id); err != nil {
		response.InternalError(c, "Erreur lors de la suppression du message")
		return
	}
	response.OK(c, "Message supprimé", nil)
}

// ---- Admin: remote control --------------------------------------------

func defaultControl() models.AppControl {
	return models.AppControl{
		Title:   "Flex",
		Message: "Une mise à jour de Flex est nécessaire pour continuer.",
	}
}

func (h *AppContentHandler) control(c *gin.Context) models.AppControl {
	setting, err := h.repo.GetSetting(c.Request.Context(), appControlKey)
	if err != nil {
		return defaultControl()
	}
	var control models.AppControl
	if err := json.Unmarshal([]byte(setting.Value), &control); err != nil {
		return defaultControl()
	}
	return control
}

func (h *AppContentHandler) GetControl(c *gin.Context) {
	response.OK(c, "Contrôle de l'application", h.control(c))
}

func (h *AppContentHandler) UpdateControl(c *gin.Context) {
	var input models.AppControl
	if err := c.ShouldBindJSON(&input); err != nil {
		response.BadRequest(c, "Données invalides: "+err.Error())
		return
	}

	payload, err := json.Marshal(input)
	if err != nil {
		response.InternalError(c, "Configuration invalide")
		return
	}
	if err := h.repo.UpsertSetting(c.Request.Context(), appControlKey, string(payload)); err != nil {
		response.InternalError(c, "Erreur lors de l'enregistrement du contrôle")
		return
	}
	response.OK(c, "Contrôle de l'application mis à jour", input)
}
