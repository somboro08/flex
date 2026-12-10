package services

import (
	"bytes"
	"crypto/tls"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/smtp"
	"strings"
	"time"

	"github.com/rs/zerolog/log"
	"github.com/somboro08/flex-api/internal/config"
)

// resendAPIURL is a variable so tests can point the client at a local server.
var resendAPIURL = "https://api.resend.com/emails"

type EmailService struct {
	cfg    config.EmailConfig
	client *http.Client
}

func NewEmailService(cfg config.EmailConfig) *EmailService {
	return &EmailService{
		cfg: cfg,
		client: &http.Client{
			Timeout: 15 * time.Second,
		},
	}
}

type EmailMessage struct {
	To      []string
	Subject string
	Body    string
	IsHTML  bool
}

// ResendConfigured reports whether a Resend API key is present.
func (s *EmailService) ResendConfigured() bool {
	return strings.TrimSpace(s.cfg.ResendAPIKey) != ""
}

// SMTPConfigured reports whether the SMTP fallback has all required values.
func (s *EmailService) SMTPConfigured() bool {
	return s.cfg.SMTPHost != "" && s.cfg.Username != "" && s.cfg.Password != ""
}

// FromAddress returns the configured sender address.
func (s *EmailService) FromAddress() string {
	return strings.TrimSpace(s.cfg.FromAddress)
}

// Send delivers an email. When a Resend API key is configured it is tried
// first; if that fails (or no key is set) the SMTP sender is used as a
// fallback so a Resend outage never blocks account flows.
func (s *EmailService) Send(msg EmailMessage) error {
	if len(msg.To) == 0 {
		return fmt.Errorf("email: no recipients")
	}

	var resendErr error
	if s.ResendConfigured() {
		if err := s.sendViaResend(msg); err == nil {
			log.Info().
				Strs("to", msg.To).
				Str("subject", msg.Subject).
				Str("provider", "resend").
				Msg("email sent")
			return nil
		} else {
			resendErr = err
			log.Warn().
				Err(err).
				Strs("to", msg.To).
				Msg("Resend delivery failed, falling back to SMTP")
		}
	}

	if s.SMTPConfigured() {
		if err := s.sendViaSMTP(msg); err == nil {
			return nil
		} else if resendErr != nil {
			return fmt.Errorf("email delivery failed (resend: %v; smtp: %w)", resendErr, err)
		} else {
			return err
		}
	}

	if resendErr != nil {
		return fmt.Errorf("resend delivery failed and SMTP is not configured: %w", resendErr)
	}

	log.Warn().Msg("email not sent: neither Resend nor SMTP is configured")
	return nil
}

func (s *EmailService) sendViaResend(msg EmailMessage) error {
	from := s.FromAddress()
	if from == "" {
		return fmt.Errorf("EMAIL_FROM is not set; Resend requires a verified sender")
	}

	payload := map[string]any{
		"from":    from,
		"to":      msg.To,
		"subject": msg.Subject,
	}
	if msg.IsHTML {
		payload["html"] = msg.Body
	} else {
		payload["text"] = msg.Body
	}

	raw, err := json.Marshal(payload)
	if err != nil {
		return fmt.Errorf("encode resend payload: %w", err)
	}

	req, err := http.NewRequest(http.MethodPost, resendAPIURL, bytes.NewReader(raw))
	if err != nil {
		return fmt.Errorf("build resend request: %w", err)
	}
	req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(s.cfg.ResendAPIKey))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json")

	resp, err := s.client.Do(req)
	if err != nil {
		return fmt.Errorf("resend request: %w", err)
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return fmt.Errorf("resend API returned %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}

	return nil
}

func (s *EmailService) sendViaSMTP(msg EmailMessage) error {
	if !s.SMTPConfigured() {
		return fmt.Errorf("SMTP is not configured")
	}
	from := s.FromAddress()
	if from == "" {
		return fmt.Errorf("EMAIL_FROM is not set")
	}

	auth := smtp.PlainAuth("", s.cfg.Username, s.cfg.Password, s.cfg.SMTPHost)

	headers := make(map[string]string)
	headers["From"] = from
	headers["To"] = strings.Join(msg.To, ", ")
	headers["Subject"] = msg.Subject
	headers["MIME-Version"] = "1.0"

	if msg.IsHTML {
		headers["Content-Type"] = "text/html; charset=\"UTF-8\""
	} else {
		headers["Content-Type"] = "text/plain; charset=\"UTF-8\""
	}

	var emailBody strings.Builder
	for k, v := range headers {
		emailBody.WriteString(fmt.Sprintf("%s: %s\r\n", k, v))
	}
	emailBody.WriteString("\r\n")
	emailBody.WriteString(msg.Body)

	addr := net.JoinHostPort(s.cfg.SMTPHost, fmt.Sprintf("%d", s.cfg.SMTPPort))

	dialer := &net.Dialer{Timeout: 10 * time.Second}
	conn, err := dialer.Dial("tcp", addr)
	if err != nil {
		return fmt.Errorf("failed to connect to SMTP server: %w", err)
	}
	// Bound every SMTP command: a misconfigured server must never hang the API.
	_ = conn.SetDeadline(time.Now().Add(25 * time.Second))
	defer conn.Close()

	tlsConfig := &tls.Config{ServerName: s.cfg.SMTPHost}

	var client *smtp.Client
	if s.cfg.SMTPPort == 465 {
		// Implicit TLS (SMTPS).
		tlsConn := tls.Client(conn, tlsConfig)
		if err := tlsConn.Handshake(); err != nil {
			return fmt.Errorf("SMTP TLS handshake failed: %w", err)
		}
		client, err = smtp.NewClient(tlsConn, s.cfg.SMTPHost)
	} else {
		// Plain connection upgraded with STARTTLS (usual ports 25/587).
		client, err = smtp.NewClient(conn, s.cfg.SMTPHost)
		if err == nil {
			if ok, _ := client.Extension("STARTTLS"); ok {
				if err := client.StartTLS(tlsConfig); err != nil {
					client.Close()
					return fmt.Errorf("SMTP STARTTLS failed: %w", err)
				}
			}
		}
	}
	if err != nil {
		return fmt.Errorf("failed to create SMTP client: %w", err)
	}
	defer client.Close()

	if err := client.Auth(auth); err != nil {
		return fmt.Errorf("SMTP auth failed: %w", err)
	}

	if err := client.Mail(from); err != nil {
		return fmt.Errorf("failed to set sender: %w", err)
	}

	for _, to := range msg.To {
		if err := client.Rcpt(to); err != nil {
			return fmt.Errorf("failed to set recipient %s: %w", to, err)
		}
	}

	w, err := client.Data()
	if err != nil {
		return fmt.Errorf("failed to start data: %w", err)
	}

	if _, err := w.Write([]byte(emailBody.String())); err != nil {
		return fmt.Errorf("failed to write email body: %w", err)
	}

	if err := w.Close(); err != nil {
		return fmt.Errorf("failed to close data writer: %w", err)
	}

	client.Quit()

	log.Info().
		Strs("to", msg.To).
		Str("subject", msg.Subject).
		Str("provider", "smtp").
		Msg("email sent")
	return nil
}

// emailLayout wraps transactional content in a simple branded HTML shell.
func emailLayout(title, content string) string {
	return fmt.Sprintf(`<!doctype html>
<html lang="fr">
  <body style="margin:0;padding:0;background:#f4f5f7;font-family:-apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;">
    <table role="presentation" width="100%%" cellpadding="0" cellspacing="0" style="padding:32px 16px;">
      <tr><td align="center">
        <table role="presentation" width="100%%" cellpadding="0" cellspacing="0" style="max-width:520px;background:#ffffff;border-radius:16px;overflow:hidden;box-shadow:0 8px 30px rgba(0,0,0,0.06);">
          <tr><td style="background:#0f172a;padding:24px 32px;">
            <span style="font-size:22px;font-weight:800;letter-spacing:3px;color:#ffffff;">FLEX</span>
          </td></tr>
          <tr><td style="padding:32px;">
            <h1 style="margin:0 0 16px;font-size:20px;color:#0f172a;">%s</h1>
            <div style="font-size:15px;line-height:1.6;color:#334155;">%s</div>
          </td></tr>
          <tr><td style="padding:20px 32px;background:#f8fafc;font-size:12px;color:#94a3b8;">
            Flex — Réservation de logements certifiés en Afrique de l'Ouest.
          </td></tr>
        </table>
      </td></tr>
    </table>
  </body>
</html>`, title, content)
}

// SendOTPEmail sends a branded one-time-code email. The purpose selects the
// wording so verification and password reset share the same template.
func (s *EmailService) SendOTPEmail(to, code, purpose string) error {
	title := "Vérification de votre compte"
	subject := "Flex - Vérification de votre compte"
	intro := "Voici votre code de vérification Flex :"

	if purpose == "password_reset" {
		title = "Réinitialisation de votre mot de passe"
		subject = "Flex - Réinitialisation de votre mot de passe"
		intro = "Voici votre code de réinitialisation Flex :"
	}

	body := emailLayout(title, fmt.Sprintf(`
		<p>%s</p>
		<p style="margin:24px 0;text-align:center;">
			<span style="display:inline-block;padding:14px 24px;border-radius:12px;background:#eef2ff;font-size:28px;font-weight:800;letter-spacing:8px;color:#3730a3;">%s</span>
		</p>
		<p>Ce code expire dans %d minutes. Si vous n'êtes pas à l'origine de cette demande, ignorez cet email.</p>
	`, intro, code, otpExpiryMinutes))

	return s.Send(EmailMessage{
		To:      []string{to},
		Subject: subject,
		Body:    body,
		IsHTML:  true,
	})
}

// SendVerificationEmail is kept as a convenience alias for account verification.
func (s *EmailService) SendVerificationEmail(to, code string) error {
	return s.SendOTPEmail(to, code, "verification")
}

func (s *EmailService) SendWelcomeEmail(to, prenom string) error {
	body := emailLayout("Bienvenue sur Flex !", fmt.Sprintf(`
		<p>Bonjour %s,</p>
		<p><strong>Félicitations, votre inscription est réussie !</strong> 🎉</p>
		<p>Vous faites maintenant partie de Flex, la plateforme qui simplifie la location de logements certifiés en Afrique de l'Ouest.</p>
		<p>Avec Flex, vous pouvez :</p>
		<ul style="padding-left:20px;margin:12px 0;">
			<li style="margin-bottom:8px;"><strong>Accéder à n'importe quelle location de façon sécurisée</strong> : chaque logement est vérifié et chaque paiement est protégé.</li>
			<li style="margin-bottom:8px;"><strong>Publier vos propres locations</strong> et toucher des voyageurs partout dans la région.</li>
		</ul>
		<p>Que vous cherchiez une chambre, un studio ou un appartement, ou que vous souhaitiez mettre votre bien en location, tout se passe sur Flex.</p>
		<p>À très vite,<br/>L'équipe Flex</p>
	`, prenom))

	return s.Send(EmailMessage{
		To:      []string{to},
		Subject: "Bienvenue sur Flex 🎉 Votre compte est prêt",
		Body:    body,
		IsHTML:  true,
	})
}
