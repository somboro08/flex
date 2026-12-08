package services

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/somboro08/flex-api/internal/config"
)

// withResendServer points the Resend client at a test server for the duration
// of the test and restores the production URL afterwards.
func withResendServer(t *testing.T, handler http.HandlerFunc) *httptest.Server {
	t.Helper()
	server := httptest.NewServer(handler)
	oldURL := resendAPIURL
	resendAPIURL = server.URL
	t.Cleanup(func() {
		resendAPIURL = oldURL
		server.Close()
	})
	return server
}

func TestSendUsesResendWhenConfigured(t *testing.T) {
	var gotAuth string
	var gotPayload map[string]any

	withResendServer(t, func(w http.ResponseWriter, r *http.Request) {
		gotAuth = r.Header.Get("Authorization")
		body, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(body, &gotPayload)
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"id":"email_123"}`))
	})

	svc := NewEmailService(config.EmailConfig{
		ResendAPIKey: "re_test_key",
		FromAddress:  "Flex <noreply@flex.bj>",
	})

	err := svc.Send(EmailMessage{
		To:      []string{"user@example.com"},
		Subject: "Bienvenue",
		Body:    "<p>Bonjour</p>",
		IsHTML:  true,
	})
	if err != nil {
		t.Fatalf("Send returned error: %v", err)
	}

	if gotAuth != "Bearer re_test_key" {
		t.Errorf("Authorization = %q, want %q", gotAuth, "Bearer re_test_key")
	}
	if gotPayload["from"] != "Flex <noreply@flex.bj>" {
		t.Errorf("from = %v", gotPayload["from"])
	}
	if gotPayload["subject"] != "Bienvenue" {
		t.Errorf("subject = %v", gotPayload["subject"])
	}
	if gotPayload["html"] != "<p>Bonjour</p>" {
		t.Errorf("html = %v", gotPayload["html"])
	}
	if _, hasText := gotPayload["text"]; hasText {
		t.Errorf("HTML email must not send a text field")
	}

	recipients, ok := gotPayload["to"].([]any)
	if !ok || len(recipients) != 1 || recipients[0] != "user@example.com" {
		t.Errorf("to = %v", gotPayload["to"])
	}
}

func TestSendUsesTextForPlainMessages(t *testing.T) {
	var gotPayload map[string]any

	withResendServer(t, func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		_ = json.Unmarshal(body, &gotPayload)
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"id":"email_123"}`))
	})

	svc := NewEmailService(config.EmailConfig{
		ResendAPIKey: "re_test_key",
		FromAddress:  "noreply@flex.bj",
	})
	if err := svc.Send(EmailMessage{To: []string{"user@example.com"}, Subject: "Code", Body: "123456"}); err != nil {
		t.Fatalf("Send returned error: %v", err)
	}

	if gotPayload["text"] != "123456" {
		t.Errorf("text = %v", gotPayload["text"])
	}
	if _, hasHTML := gotPayload["html"]; hasHTML {
		t.Errorf("plain message must not send an html field")
	}
}

func TestSendReturnsErrorWhenResendFailsAndSMTPMissing(t *testing.T) {
	withResendServer(t, func(w http.ResponseWriter, r *http.Request) {
		http.Error(w, `{"message":"invalid api key"}`, http.StatusUnauthorized)
	})

	svc := NewEmailService(config.EmailConfig{
		ResendAPIKey: "bad_key",
		FromAddress:  "noreply@flex.bj",
	})

	if err := svc.Send(EmailMessage{To: []string{"user@example.com"}, Subject: "Test", Body: "body"}); err == nil {
		t.Fatal("expected an error when Resend fails and SMTP is not configured")
	}
}

func TestSendWithoutProviderIsNoop(t *testing.T) {
	svc := NewEmailService(config.EmailConfig{})

	if err := svc.Send(EmailMessage{To: []string{"user@example.com"}, Subject: "Test", Body: "body"}); err != nil {
		t.Fatalf("development mode should not fail: %v", err)
	}
}

func TestSendRequiresRecipient(t *testing.T) {
	svc := NewEmailService(config.EmailConfig{ResendAPIKey: "re_test_key", FromAddress: "noreply@flex.bj"})

	if err := svc.Send(EmailMessage{Subject: "Test", Body: "body"}); err == nil {
		t.Fatal("expected an error when no recipient is provided")
	}
}
