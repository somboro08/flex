package handlers

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/rand"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/rs/zerolog/log"
	"github.com/somboro08/flex-api/internal/config"
	"github.com/somboro08/flex-api/internal/middleware"
	"github.com/somboro08/flex-api/internal/models"
	"github.com/somboro08/flex-api/internal/repository"
	"github.com/somboro08/flex-api/internal/services"
	"github.com/somboro08/flex-api/pkg/response"
)

const maxWebhookBody = 1 << 20 // 1 MiB

type PaymentHandler struct {
	paymentRepo *repository.PaymentRepository
	bookingRepo *repository.BookingRepository
	notifier    *services.Notifier
	cfg         config.PaymentConfig
}

func NewPaymentHandler(
	paymentRepo *repository.PaymentRepository,
	bookingRepo *repository.BookingRepository,
	notifier *services.Notifier,
	cfg config.PaymentConfig,
) *PaymentHandler {
	return &PaymentHandler{
		paymentRepo: paymentRepo,
		bookingRepo: bookingRepo,
		notifier:    notifier,
		cfg:         cfg,
	}
}

type createPaymentInput struct {
	BookingID   string  `json:"bookingId" binding:"required"`
	Method      string  `json:"method" binding:"required"`
	PhoneNumber *string `json:"phoneNumber"`
}

var validPaymentMethods = map[models.PaymentMethod]bool{
	models.PayMethodMTN: true, models.PayMethodMoov: true, models.PayMethodWave: true,
	models.PayMethodCard: true, models.PayMethodCash: true, models.PayMethodCinet: true,
}

// Create records a payment intent. In simulation mode (development, or an
// explicit PAYMENTS_SIMULATION=true) the provider is assumed to succeed
// immediately. In every other environment the payment stays "pending" until a
// signed provider webhook confirms it, so production can never mark a booking
// paid without real money moving.
func (h *PaymentHandler) Create(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)

	var input createPaymentInput
	if err := c.ShouldBindJSON(&input); err != nil {
		response.BadRequest(c, "Données invalides")
		return
	}

	method := models.PaymentMethod(input.Method)
	if !validPaymentMethods[method] {
		response.BadRequest(c, "Méthode de paiement invalide")
		return
	}

	bookingID, err := uuid.Parse(input.BookingID)
	if err != nil {
		response.BadRequest(c, "ID de réservation invalide")
		return
	}

	booking, err := h.bookingRepo.FindByID(c.Request.Context(), bookingID)
	if err != nil {
		response.NotFound(c, "Réservation non trouvée")
		return
	}

	if booking.VoyageurID != userID {
		response.Forbidden(c, "Vous ne pouvez pas payer cette réservation")
		return
	}

	if booking.IsPaid {
		response.Error(c, http.StatusConflict, "ALREADY_PAID", "Cette réservation est déjà payée")
		return
	}

	if booking.Status == models.BookingCancelled {
		response.Error(c, http.StatusConflict, "BOOKING_CANCELLED", "Cette réservation a été annulée")
		return
	}

	if method == models.PayMethodMTN || method == models.PayMethodMoov || method == models.PayMethodWave {
		if input.PhoneNumber == nil || strings.TrimSpace(*input.PhoneNumber) == "" {
			response.BadRequest(c, "Numéro de téléphone requis pour le paiement mobile")
			return
		}
	}

	providerRef := fmt.Sprintf("FLEX-%d-%04d", time.Now().Unix(), rand.Intn(10000))

	payment := &models.Payment{
		BookingID:   booking.ID,
		UserID:      userID,
		Amount:      booking.MontantTotal,
		Currency:    "XOF",
		Method:      method,
		Status:      models.PayStatusPending,
		ProviderRef: &providerRef,
		PhoneNumber: input.PhoneNumber,
	}

	if h.cfg.Simulation {
		now := time.Now().UTC()
		payment.Status = models.PayStatusCompleted
		payment.PaidAt = &now
	}

	if err := h.paymentRepo.Create(c.Request.Context(), payment); err != nil {
		response.InternalError(c, "Erreur lors de l'enregistrement du paiement")
		return
	}

	if !h.cfg.Simulation {
		// The provider will confirm (or reject) this intent through the signed
		// webhook. The client must poll the booking/payment status.
		response.Success(c, http.StatusAccepted, "Paiement en attente de confirmation du fournisseur", gin.H{
			"payment": payment,
			"booking": booking,
		})
		return
	}

	updates := map[string]interface{}{
		"is_paid":        true,
		"payment_status": models.PayStatusCompleted,
		"payment_method": method,
		"transaction_id": providerRef,
	}
	if err := h.bookingRepo.UpdateFields(c.Request.Context(), booking.ID, updates); err != nil {
		response.InternalError(c, "Erreur lors de la mise à jour de la réservation")
		return
	}

	ref := booking.ID.String()
	title := "votre logement"
	if booking.Listing.Titre != "" {
		title = booking.Listing.Titre
	}
	h.notifier.Notify(c.Request.Context(), booking.HoteID, models.NotifPaymentReceived,
		"Paiement reçu",
		"Le paiement de la réservation pour "+title+" a été reçu", &ref)

	booking.IsPaid = true
	booking.PaymentStatus = models.PayStatusCompleted
	booking.PaymentMethod = &method
	booking.TransactionID = &providerRef

	response.Created(c, "Paiement effectué avec succès", gin.H{
		"payment": payment,
		"booking": booking,
	})
}

func (h *PaymentHandler) ListMine(c *gin.Context) {
	userID, _ := middleware.GetUserID(c)

	payments, err := h.paymentRepo.FindByUserID(c.Request.Context(), userID)
	if err != nil {
		response.InternalError(c, "Erreur lors de la récupération des paiements")
		return
	}

	response.OK(c, "Mes paiements", payments)
}

func (h *PaymentHandler) GetByID(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		response.BadRequest(c, "ID invalide")
		return
	}

	userID, _ := middleware.GetUserID(c)
	role, _ := middleware.GetRole(c)

	payment, err := h.paymentRepo.FindByID(c.Request.Context(), id)
	if err != nil {
		response.NotFound(c, "Paiement non trouvé")
		return
	}

	if payment.UserID != userID && role != "agent" {
		response.Forbidden(c, "Accès refusé")
		return
	}

	response.OK(c, "Détails du paiement", payment)
}

type paymentWebhookInput struct {
	TransactionID string `json:"transaction_id"`
	Status        string `json:"status"`
	ProviderRef   string `json:"provider_ref"`
	Method        string `json:"method"`
}

// HandleWebhook receives asynchronous provider callbacks.
//
// Security: the raw body is authenticated with an HMAC-SHA256 signature
// (X-Flex-Signature, or X-Webhook-Signature with an optional "sha256=" prefix)
// using PAYMENT_WEBHOOK_SECRET. When no secret is configured the endpoint fails
// closed in production; it is only usable without a signature in development
// while payment simulation is explicitly enabled.
func (h *PaymentHandler) HandleWebhook(c *gin.Context) {
	body, err := io.ReadAll(io.LimitReader(c.Request.Body, maxWebhookBody))
	if err != nil {
		response.BadRequest(c, "Corps de requête illisible")
		return
	}

	if err := h.verifyWebhookSignature(c, body); err != nil {
		log.Warn().Err(err).Str("ip", c.ClientIP()).Msg("rejected payment webhook")
		response.Error(c, http.StatusUnauthorized, "INVALID_SIGNATURE", "Signature du webhook invalide")
		return
	}

	var input paymentWebhookInput
	if err := json.Unmarshal(body, &input); err != nil {
		response.BadRequest(c, "Payload webhook invalide")
		return
	}

	ref := strings.TrimSpace(input.TransactionID)
	if ref == "" {
		ref = strings.TrimSpace(input.ProviderRef)
	}
	if ref == "" {
		response.BadRequest(c, "Référence de transaction manquante")
		return
	}

	payment, err := h.paymentRepo.FindByProviderRef(c.Request.Context(), ref)
	if err != nil {
		// Acknowledge unknown references so a provider does not retry forever,
		// but never mutate anything.
		log.Warn().Str("provider_ref", ref).Msg("webhook for unknown payment reference")
		response.OK(c, "Webhook ignoré", gin.H{"processed": false, "reason": "unknown_reference"})
		return
	}

	status := models.PayStatusCompleted
	switch strings.ToUpper(strings.TrimSpace(input.Status)) {
	case "FAILED", "CANCELLED", "CANCELED", "REJECTED", "DECLINED":
		status = models.PayStatusFailed
	case "PENDING", "PROCESSING":
		status = models.PayStatusProcessing
	}

	// Idempotency: replaying the same successful callback must not notify the
	// host twice or corrupt the booking.
	if payment.Status == status && (status != models.PayStatusCompleted || payment.PaidAt != nil) {
		response.OK(c, "Webhook déjà traité", gin.H{
			"transaction_id": ref,
			"status":         payment.Status,
			"processed":      true,
		})
		return
	}

	ctx := c.Request.Context()
	if status == models.PayStatusCompleted {
		now := time.Now().UTC()
		if err := h.paymentRepo.UpdateFields(ctx, payment.ID, map[string]interface{}{
			"status":  models.PayStatusCompleted,
			"paid_at": now,
		}); err != nil {
			response.InternalError(c, "Erreur lors de la mise à jour du paiement")
			return
		}
		if err := h.bookingRepo.UpdateFields(ctx, payment.BookingID, map[string]interface{}{
			"is_paid":        true,
			"payment_status": models.PayStatusCompleted,
			"payment_method": payment.Method,
			"transaction_id": ref,
		}); err != nil {
			response.InternalError(c, "Erreur lors de la mise à jour de la réservation")
			return
		}

		if booking, err := h.bookingRepo.FindByID(ctx, payment.BookingID); err == nil {
			bookingRef := booking.ID.String()
			title := "votre logement"
			if booking.Listing.Titre != "" {
				title = booking.Listing.Titre
			}
			h.notifier.Notify(ctx, booking.HoteID, models.NotifPaymentReceived,
				"Paiement reçu",
				"Le paiement de la réservation pour "+title+" a été reçu", &bookingRef)
		}
	} else {
		if err := h.paymentRepo.UpdateStatus(ctx, payment.ID, status); err != nil {
			response.InternalError(c, "Erreur lors de la mise à jour du paiement")
			return
		}
		if status == models.PayStatusFailed {
			if err := h.bookingRepo.UpdateFields(ctx, payment.BookingID, map[string]interface{}{
				"payment_status": models.PayStatusFailed,
			}); err != nil {
				response.InternalError(c, "Erreur lors de la mise à jour de la réservation")
				return
			}
		}
	}

	response.OK(c, "Webhook traité avec succès", gin.H{
		"transaction_id": ref,
		"status":         status,
		"processed":      true,
	})
}

// verifyWebhookSignature enforces a constant-time HMAC check over the raw body.
func (h *PaymentHandler) verifyWebhookSignature(c *gin.Context, body []byte) error {
	secret := strings.TrimSpace(h.cfg.WebhookSecret)
	if secret == "" {
		// Fail closed outside development. Even in development the unsigned
		// path requires simulation mode, so a real deployment cannot be tricked
		// into confirming payments.
		if !h.cfg.Simulation {
			return errors.New("payment webhook secret is not configured")
		}
		return nil
	}

	provided := strings.TrimSpace(c.GetHeader("X-Flex-Signature"))
	if provided == "" {
		provided = strings.TrimSpace(c.GetHeader("X-Webhook-Signature"))
	}
	if provided == "" {
		provided = strings.TrimSpace(c.GetHeader("X-Signature"))
	}
	provided = strings.TrimSpace(strings.TrimPrefix(provided, "sha256="))
	if provided == "" {
		return errors.New("missing webhook signature")
	}

	expected := hmac.New(sha256.New, []byte(secret))
	expected.Write(body)
	expectedHex := hex.EncodeToString(expected.Sum(nil))

	providedBytes, err := hex.DecodeString(provided)
	if err != nil {
		return errors.New("malformed webhook signature")
	}
	expectedBytes, _ := hex.DecodeString(expectedHex)
	if !hmac.Equal(providedBytes, expectedBytes) {
		return errors.New("webhook signature mismatch")
	}
	return nil
}
