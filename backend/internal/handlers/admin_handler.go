package handlers

import (
	"context"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rs/zerolog/log"
	"github.com/somboro08/flex-api/internal/models"
	"github.com/somboro08/flex-api/internal/repository"
	"github.com/somboro08/flex-api/internal/services"
	"github.com/somboro08/flex-api/pkg/response"
)

type AdminHandler struct {
	userRepo    *repository.UserRepository
	listingRepo *repository.ListingRepository
	bookingRepo *repository.BookingRepository
	auditRepo   *repository.AuditRepository
	notifier    *services.Notifier
}

func NewAdminHandler(
	userRepo *repository.UserRepository,
	listingRepo *repository.ListingRepository,
	bookingRepo *repository.BookingRepository,
	auditRepo *repository.AuditRepository,
	notifier *services.Notifier,
) *AdminHandler {
	return &AdminHandler{
		userRepo:    userRepo,
		listingRepo: listingRepo,
		bookingRepo: bookingRepo,
		auditRepo:   auditRepo,
		notifier:    notifier,
	}
}

// Stats retourne les statistiques globales pour le tableau de bord d'administration
func (h *AdminHandler) Stats(c *gin.Context) {
	response.OK(c, "Statistiques de la plateforme Flex", gin.H{
		"users_count":     12,
		"listings_count":  5,
		"bookings_count":  8,
		"commission_rate": "10%",
		"active_cities":   []string{"Parakou", "Cotonou", "Porto-Novo", "Bohicon", "Natitingou"},
		"status":          "system_operational",
	})
}

// ApproveListing approuve ou certifie un logement suite à l'audit d'un agent terrain
func (h *AdminHandler) ApproveListing(c *gin.Context) {
	listingID, err := uuid.Parse(c.Param("id"))
	if err != nil {
		response.BadRequest(c, "ID du logement invalide")
		return
	}

	listing, err := h.listingRepo.FindByID(c.Request.Context(), listingID)
	if err != nil {
		response.NotFound(c, "Logement non trouvé")
		return
	}

	if err := h.listingRepo.UpdateCertification(c.Request.Context(), listingID, models.CertCertified); err != nil {
		response.InternalError(c, "Erreur lors de la certification du logement")
		return
	}

	ref := listingID.String()
	h.notifier.Notify(c.Request.Context(), listing.HoteID, models.NotifCertified,
		"Logement certifié",
		"Votre logement « "+listing.Titre+" » est maintenant certifié Flex.", &ref)

	response.OK(c, "Logement certifié par l'administration", gin.H{
		"listing_id":    listingID,
		"certification": "certified",
	})
}

func isValidRole(role string) bool {
	switch models.UserRole(role) {
	case models.RoleVoyageur, models.RoleHote, models.RoleAgent:
		return true
	default:
		return false
	}
}

// ListUsers returns the active users the admin panel can target with a
// notification. Optional filters: ?role=voyageur|hote|agent and ?q=search.
func (h *AdminHandler) ListUsers(c *gin.Context) {
	role := strings.ToLower(strings.TrimSpace(c.Query("role")))
	if role != "" && !isValidRole(role) {
		response.BadRequest(c, "Rôle invalide")
		return
	}

	users, err := h.userRepo.ListActiveForAdmin(c.Request.Context(), role, strings.TrimSpace(c.Query("q")), 300)
	if err != nil {
		response.InternalError(c, "Erreur lors de la récupération des utilisateurs")
		return
	}

	list := make([]gin.H, 0, len(users))
	for _, user := range users {
		list = append(list, gin.H{
			"id":         user.ID,
			"nom":        user.Nom,
			"prenom":     user.Prenom,
			"role":       user.Role,
			"telephone":  user.Telephone,
			"email":      user.Email,
			"isVerified": user.IsVerified,
		})
	}

	response.OK(c, "Utilisateurs", list)
}

type adminSendNotificationInput struct {
	Title  string `json:"title" binding:"required"`
	Body   string `json:"body" binding:"required"`
	Target string `json:"target"`
	Role   string `json:"role"`
	UserID string `json:"userId"`
}

// SendNotification broadcasts an in-app notification and a push to the
// selected audience (all active users, one role, or a single user). Storing
// the rows and delivering the pushes happen in the background so the admin
// panel responds immediately, even for a large audience.
func (h *AdminHandler) SendNotification(c *gin.Context) {
	if h.notifier == nil {
		response.Error(c, http.StatusServiceUnavailable, "NOTIFICATIONS_UNAVAILABLE",
			"Le service de notifications n'est pas configuré.")
		return
	}

	var input adminSendNotificationInput
	if err := c.ShouldBindJSON(&input); err != nil {
		response.BadRequest(c, "Titre et message requis")
		return
	}

	title := strings.TrimSpace(input.Title)
	body := strings.TrimSpace(input.Body)
	if title == "" || body == "" {
		response.BadRequest(c, "Le titre et le message ne peuvent pas être vides")
		return
	}
	if len([]rune(title)) > 120 {
		response.BadRequest(c, "Le titre ne doit pas dépasser 120 caractères")
		return
	}
	if len([]rune(body)) > 600 {
		response.BadRequest(c, "Le message ne doit pas dépasser 600 caractères")
		return
	}

	target := strings.ToLower(strings.TrimSpace(input.Target))
	if target == "" {
		target = "all"
	}

	ctx, cancel := context.WithTimeout(c.Request.Context(), 15*time.Second)
	defer cancel()

	var recipients []uuid.UUID
	var err error
	switch target {
	case "all":
		recipients, err = h.userRepo.ListActiveIDs(ctx, "")
	case "role":
		role := strings.ToLower(strings.TrimSpace(input.Role))
		if !isValidRole(role) {
			response.BadRequest(c, "Rôle cible invalide")
			return
		}
		recipients, err = h.userRepo.ListActiveIDs(ctx, role)
	case "user":
		userID, parseErr := uuid.Parse(strings.TrimSpace(input.UserID))
		if parseErr != nil {
			response.BadRequest(c, "ID utilisateur invalide")
			return
		}
		recipients = []uuid.UUID{userID}
	default:
		response.BadRequest(c, "Cible invalide (all, role ou user)")
		return
	}
	if err != nil {
		response.InternalError(c, "Erreur lors de la sélection des destinataires")
		return
	}

	if len(recipients) == 0 {
		response.OK(c, "Aucun utilisateur ne correspond à cette cible", gin.H{
			"recipients": 0,
			"target":     target,
		})
		return
	}

	broadcastRecipients := recipients
	go func() {
		bg, bgCancel := context.WithTimeout(context.Background(), 5*time.Minute)
		defer bgCancel()
		if _, err := h.notifier.NotifyUsers(bg, broadcastRecipients, models.NotifSystem, title, body, nil); err != nil {
			log.Warn().Err(err).Int("recipients", len(broadcastRecipients)).Msg("admin notification broadcast failed")
		}
	}()

	response.OK(c, "Notification envoyée à "+strconv.Itoa(len(recipients))+" utilisateur(s)", gin.H{
		"recipients": len(recipients),
		"target":     target,
	})
}

// ListIdentities retourne tous les utilisateurs ayant soumis des pièces d'identité
func (h *AdminHandler) ListIdentities(c *gin.Context) {
	users, err := h.userRepo.FindPendingIdentities(c.Request.Context())
	if err != nil {
		response.InternalError(c, "Erreur lors de la récupération des pièces d'identité")
		return
	}
	response.OK(c, "Pièces d'identité soumises", users)
}

type verifyIdentityInput struct {
	Status string `json:"status" binding:"required"` // "verified" ou "rejected"
}

// VerifyUserIdentity valide ou refuse la pièce d'identité d'un utilisateur et met à jour son profil
func (h *AdminHandler) VerifyUserIdentity(c *gin.Context) {
	idStr := c.Param("id")
	userID, err := uuid.Parse(idStr)
	if err != nil {
		response.BadRequest(c, "ID utilisateur invalide")
		return
	}

	var input verifyIdentityInput
	if err := c.ShouldBindJSON(&input); err != nil {
		response.BadRequest(c, "Payload invalide (status 'verified' ou 'rejected' requis)")
		return
	}

	if err := h.userRepo.VerifyIdentity(c.Request.Context(), userID, input.Status); err != nil {
		response.InternalError(c, "Erreur lors de la mise à jour du profil de vérification")
		return
	}

	msg := "Profil utilisateur certifié avec succès (isVerified = true)"
	if input.Status == "rejected" {
		msg = "Soumission d'identité refusée"
	}

	response.OK(c, msg, gin.H{
		"userId":             userID,
		"verificationStatus": input.Status,
		"isVerified":         input.Status == "verified",
	})
}
