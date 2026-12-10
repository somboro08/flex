package handlers

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/somboro08/flex-api/internal/config"
)

func webhookContext(t *testing.T, body string, headers map[string]string) *gin.Context {
	t.Helper()
	gin.SetMode(gin.TestMode)
	c, _ := gin.CreateTestContext(httptest.NewRecorder())
	c.Request = httptest.NewRequest(http.MethodPost, "/api/v1/payments/webhook", strings.NewReader(body))
	for key, value := range headers {
		c.Request.Header.Set(key, value)
	}
	return c
}

func sign(body, secret string) string {
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(body))
	return hex.EncodeToString(mac.Sum(nil))
}

func TestVerifyWebhookSignatureAcceptsValidHMAC(t *testing.T) {
	const body = `{"transaction_id":"FLEX-1","status":"APPROVED"}`
	h := &PaymentHandler{cfg: config.PaymentConfig{WebhookSecret: "super-secret"}}
	c := webhookContext(t, body, map[string]string{"X-Flex-Signature": sign(body, "super-secret")})

	if err := h.verifyWebhookSignature(c, []byte(body)); err != nil {
		t.Fatalf("expected valid signature, got %v", err)
	}
}

func TestVerifyWebhookSignatureAcceptsPrefixedSignature(t *testing.T) {
	const body = `{"transaction_id":"FLEX-1","status":"APPROVED"}`
	h := &PaymentHandler{cfg: config.PaymentConfig{WebhookSecret: "super-secret"}}
	c := webhookContext(t, body, map[string]string{"X-Webhook-Signature": "sha256=" + sign(body, "super-secret")})

	if err := h.verifyWebhookSignature(c, []byte(body)); err != nil {
		t.Fatalf("expected prefixed signature to be accepted, got %v", err)
	}
}

func TestVerifyWebhookSignatureRejectsInvalidOrMissing(t *testing.T) {
	const body = `{"transaction_id":"FLEX-1","status":"APPROVED"}`
	h := &PaymentHandler{cfg: config.PaymentConfig{WebhookSecret: "super-secret"}}

	missing := webhookContext(t, body, nil)
	if err := h.verifyWebhookSignature(missing, []byte(body)); err == nil {
		t.Fatal("missing signature must be rejected")
	}

	wrong := webhookContext(t, body, map[string]string{"X-Flex-Signature": sign(body, "other-secret")})
	if err := h.verifyWebhookSignature(wrong, []byte(body)); err == nil {
		t.Fatal("signature made with another secret must be rejected")
	}

	malformed := webhookContext(t, body, map[string]string{"X-Flex-Signature": "not-hex"})
	if err := h.verifyWebhookSignature(malformed, []byte(body)); err == nil {
		t.Fatal("malformed signature must be rejected")
	}
}

func TestVerifyWebhookSignatureFailsClosedWithoutSecret(t *testing.T) {
	const body = `{}`
	c := webhookContext(t, body, nil)

	production := &PaymentHandler{cfg: config.PaymentConfig{Simulation: false}}
	if err := production.verifyWebhookSignature(c, []byte(body)); err == nil {
		t.Fatal("unsigned webhook must be rejected when simulation is disabled")
	}

	development := &PaymentHandler{cfg: config.PaymentConfig{Simulation: true}}
	if err := development.verifyWebhookSignature(c, []byte(body)); err != nil {
		t.Fatalf("development simulation mode should allow unsigned webhooks, got %v", err)
	}
}
