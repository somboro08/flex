package services

import (
	"bytes"
	"context"
	"crypto"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/rs/zerolog/log"
)

const (
	fcmScope           = "https://www.googleapis.com/auth/firebase.messaging"
	defaultFCMTokenURL = "https://oauth2.googleapis.com/token"
	fcmSendURLFormat   = "https://fcm.googleapis.com/v1/projects/%s/messages:send"
)

// PushService sends Firebase Cloud Messaging HTTP v1 notifications using a
// Google service-account JSON key. It intentionally uses only the standard
// library (RS256 JWT -> OAuth2 access token) so the backend needs no extra
// Firebase SDK dependency.
//
// When no credentials are configured the service is disabled and every call
// is a no-op: Flex keeps working with in-app notifications only.
type PushService struct {
	projectID   string
	clientEmail string
	privateKey  *rsa.PrivateKey
	tokenURL    string
	httpClient  *http.Client

	mu          sync.Mutex
	accessToken string
	expiry      time.Time
}

type serviceAccountFile struct {
	ProjectID   string `json:"project_id"`
	ClientEmail string `json:"client_email"`
	PrivateKey  string `json:"private_key"`
	TokenURI    string `json:"token_uri"`
}

// PushError describes a rejected FCM request. Unregistered is true when the
// device token is stale and should be removed from the database.
type PushError struct {
	StatusCode   int
	Body         string
	Unregistered bool
}

func (e *PushError) Error() string {
	return fmt.Sprintf("fcm rejected the message (HTTP %d): %s", e.StatusCode, e.Body)
}

// NewPushService accepts either the JSON content of the service account or a
// path to that file. An empty value disables push.
func NewPushService(credentials string) *PushService {
	svc := &PushService{
		tokenURL:   defaultFCMTokenURL,
		httpClient: &http.Client{Timeout: 15 * time.Second},
	}

	credentials = strings.TrimSpace(credentials)
	if credentials == "" {
		return svc
	}

	raw := []byte(credentials)
	if !strings.HasPrefix(credentials, "{") {
		data, err := os.ReadFile(credentials)
		if err != nil {
			log.Warn().Err(err).Msg("FIREBASE_CREDENTIALS_JSON points to an unreadable file; push disabled")
			return svc
		}
		raw = data
	}

	var account serviceAccountFile
	if err := json.Unmarshal(raw, &account); err != nil {
		log.Warn().Err(err).Msg("FIREBASE_CREDENTIALS_JSON is not valid JSON; push disabled")
		return svc
	}
	if account.ProjectID == "" || account.ClientEmail == "" || account.PrivateKey == "" {
		log.Warn().Msg("FIREBASE_CREDENTIALS_JSON is missing project_id, client_email or private_key; push disabled")
		return svc
	}

	key, err := parsePrivateKey(account.PrivateKey)
	if err != nil {
		log.Warn().Err(err).Msg("FIREBASE_CREDENTIALS_JSON private_key is invalid; push disabled")
		return svc
	}

	svc.projectID = account.ProjectID
	svc.clientEmail = account.ClientEmail
	svc.privateKey = key
	if account.TokenURI != "" {
		svc.tokenURL = account.TokenURI
	}

	log.Info().Str("project_id", svc.projectID).Msg("FCM push notifications enabled")
	return svc
}

func parsePrivateKey(value string) (*rsa.PrivateKey, error) {
	block, _ := pem.Decode([]byte(value))
	if block == nil {
		return nil, fmt.Errorf("no PEM block found")
	}

	if key, err := x509.ParsePKCS8PrivateKey(block.Bytes); err == nil {
		rsaKey, ok := key.(*rsa.PrivateKey)
		if !ok {
			return nil, fmt.Errorf("private key is not RSA")
		}
		return rsaKey, nil
	}

	return x509.ParsePKCS1PrivateKey(block.Bytes)
}

func (p *PushService) Enabled() bool {
	return p != nil && p.privateKey != nil && p.projectID != "" && p.clientEmail != ""
}

// ProjectID returns the Firebase project targeted by this service. It is safe
// to expose in diagnostics: the project id is not a secret.
func (p *PushService) ProjectID() string {
	if p == nil {
		return ""
	}
	return p.projectID
}

// Send delivers one notification to one device token.
func (p *PushService) Send(ctx context.Context, token, title, body string, badge int, data map[string]string) error {
	if !p.Enabled() {
		return nil
	}

	var lastErr error
	for attempt := 0; attempt < 2; attempt++ {
		accessToken, err := p.getAccessToken(ctx)
		if err != nil {
			return err
		}

		lastErr = p.sendOnce(ctx, accessToken, token, title, body, badge, data)
		if lastErr == nil {
			return nil
		}

		var pushErr *PushError
		if attempt == 0 && isPushError(lastErr, &pushErr) && pushErr.StatusCode == 401 {
			// Access token expired between the cache check and the call.
			p.invalidateAccessToken()
			continue
		}
		return lastErr
	}
	return lastErr
}

func isPushError(err error, target **PushError) bool {
	pe, ok := err.(*PushError)
	if ok {
		*target = pe
	}
	return ok
}

func (p *PushService) sendOnce(
	ctx context.Context,
	accessToken, token, title, body string,
	badge int,
	data map[string]string,
) error {
	androidNotification := map[string]interface{}{
		"channel_id": "flex_default",
		"sound":      "default",
	}
	if badge > 0 {
		// Launchers that support badging show this count on the app icon.
		androidNotification["notification_count"] = badge
	}

	aps := map[string]interface{}{"sound": "default"}
	if badge > 0 {
		aps["badge"] = badge
	}

	message := map[string]interface{}{
		"message": map[string]interface{}{
			// The client registers a Firebase Installation ID (FID) and falls
			// back to the legacy registration token when FID registration is
			// unavailable. FCM's deprecated `token` field accepts both during
			// the migration, while `fid` only accepts a FID. Using `token` here
			// therefore keeps both identifiers deliverable.
			"token": token,
			"notification": map[string]string{
				"title": title,
				"body":  body,
			},
			"data": data,
			"android": map[string]interface{}{
				"priority":     "high",
				"notification": androidNotification,
			},
			"apns": map[string]interface{}{
				"payload": map[string]interface{}{
					"aps": aps,
				},
			},
		},
	}

	payload, err := json.Marshal(message)
	if err != nil {
		return err
	}

	url := fmt.Sprintf(fcmSendURLFormat, p.projectID)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(payload))
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+accessToken)
	req.Header.Set("Content-Type", "application/json")

	resp, err := p.httpClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()

	respBody, _ := io.ReadAll(io.LimitReader(resp.Body, 8192))
	if resp.StatusCode >= 200 && resp.StatusCode < 300 {
		return nil
	}

	return &PushError{
		StatusCode:   resp.StatusCode,
		Body:         string(respBody),
		Unregistered: isUnregistered(string(respBody)),
	}
}

func isUnregistered(body string) bool {
	upper := strings.ToUpper(body)
	// Only drop a device token when FCM explicitly reports that the
	// installation is gone. A generic 404 can also mean a wrong project id or
	// URL; deleting valid registrations in that case would silently disable
	// push for the user until the next app launch.
	return strings.Contains(upper, "UNREGISTERED") ||
		strings.Contains(upper, "REGISTRATION-TOKEN-NOT-REGISTERED") ||
		strings.Contains(upper, "SENDER_ID_MISMATCH")
}

func (p *PushService) getAccessToken(ctx context.Context) (string, error) {
	p.mu.Lock()
	defer p.mu.Unlock()

	if p.accessToken != "" && time.Now().Before(p.expiry.Add(-time.Minute)) {
		return p.accessToken, nil
	}

	now := time.Now()
	header := base64.RawURLEncoding.EncodeToString([]byte(`{"alg":"RS256","typ":"JWT"}`))
	claims, err := json.Marshal(map[string]interface{}{
		"iss":   p.clientEmail,
		"scope": fcmScope,
		"aud":   p.tokenURL,
		"iat":   now.Unix(),
		"exp":   now.Add(time.Hour).Unix(),
	})
	if err != nil {
		return "", err
	}
	signingInput := header + "." + base64.RawURLEncoding.EncodeToString(claims)
	digest := sha256.Sum256([]byte(signingInput))
	signature, err := rsa.SignPKCS1v15(rand.Reader, p.privateKey, crypto.SHA256, digest[:])
	if err != nil {
		return "", err
	}
	assertion := signingInput + "." + base64.RawURLEncoding.EncodeToString(signature)

	form := url.Values{}
	form.Set("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer")
	form.Set("assertion", assertion)

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, p.tokenURL, strings.NewReader(form.Encode()))
	if err != nil {
		return "", err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")

	resp, err := p.httpClient.Do(req)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	body, _ := io.ReadAll(io.LimitReader(resp.Body, 8192))
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", fmt.Errorf("google token endpoint returned HTTP %d: %s", resp.StatusCode, body)
	}

	var tokenResponse struct {
		AccessToken string `json:"access_token"`
		ExpiresIn   int    `json:"expires_in"`
	}
	if err := json.Unmarshal(body, &tokenResponse); err != nil {
		return "", err
	}
	if tokenResponse.AccessToken == "" {
		return "", fmt.Errorf("google token endpoint returned an empty access token")
	}
	if tokenResponse.ExpiresIn <= 0 {
		tokenResponse.ExpiresIn = 3600
	}

	p.accessToken = tokenResponse.AccessToken
	p.expiry = now.Add(time.Duration(tokenResponse.ExpiresIn) * time.Second)
	return p.accessToken, nil
}

func (p *PushService) invalidateAccessToken() {
	p.mu.Lock()
	p.accessToken = ""
	p.expiry = time.Time{}
	p.mu.Unlock()
}
