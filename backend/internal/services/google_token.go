package services

import (
	"context"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

const (
	// Google publishes the RSA keys used to sign ID tokens at this URL.
	googleJWKSURL = "https://www.googleapis.com/oauth2/v3/certs"

	// Google has used both forms of its issuer over time.
	googleIssuerLong  = "https://accounts.google.com"
	googleIssuerShort = "accounts.google.com"
)

var (
	ErrGoogleNotConfigured   = errors.New("connexion Google non configurée")
	ErrGoogleTokenInvalid    = errors.New("jeton Google invalide ou expiré")
	ErrGoogleEmailUnverified = errors.New("adresse e-mail Google non vérifiée")
)

// googleIdentity is the subset of Google ID-token claims Flex needs.
type googleIdentity struct {
	Subject       string
	Email         string
	EmailVerified bool
	Name          string
	GivenName     string
	FamilyName    string
	Picture       string
}

// googleIDTokenVerifier validates the signature, issuer, audience and expiry
// of the ID token returned by the native Google Sign-In plugin. Verification
// is done locally against Google's published JWKS, so the API does not depend
// on an extra third-party SDK at runtime.
type googleIDTokenVerifier struct {
	audiences []string
	certs     *googleCertCache
}

func newGoogleIDTokenVerifier(rawClientIDs string) *googleIDTokenVerifier {
	return newGoogleIDTokenVerifierWithURL(rawClientIDs, googleJWKSURL)
}

func newGoogleIDTokenVerifierWithURL(rawClientIDs, jwksURL string) *googleIDTokenVerifier {
	var audiences []string
	for _, part := range strings.Split(rawClientIDs, ",") {
		if id := strings.TrimSpace(part); id != "" {
			audiences = append(audiences, id)
		}
	}
	return &googleIDTokenVerifier{
		audiences: audiences,
		certs:     newGoogleCertCache(jwksURL),
	}
}

func (v *googleIDTokenVerifier) Verify(ctx context.Context, idToken string) (*googleIdentity, error) {
	if len(v.audiences) == 0 {
		return nil, ErrGoogleNotConfigured
	}

	idToken = strings.TrimSpace(idToken)
	if idToken == "" {
		return nil, ErrGoogleTokenInvalid
	}

	claims := jwt.MapClaims{}
	parser := jwt.NewParser(
		jwt.WithValidMethods([]string{"RS256"}),
		jwt.WithExpirationRequired(),
	)

	token, err := parser.ParseWithClaims(idToken, claims, func(t *jwt.Token) (interface{}, error) {
		kid, _ := t.Header["kid"].(string)
		if kid == "" {
			return nil, errors.New("google token has no key id")
		}
		return v.certs.key(ctx, kid)
	})
	if err != nil || !token.Valid {
		return nil, fmt.Errorf("%w: %v", ErrGoogleTokenInvalid, err)
	}

	issuer, err := claims.GetIssuer()
	if err != nil || (issuer != googleIssuerLong && issuer != googleIssuerShort) {
		return nil, ErrGoogleTokenInvalid
	}

	audiences, err := claims.GetAudience()
	if err != nil || !v.audienceAllowed(audiences) {
		return nil, ErrGoogleTokenInvalid
	}

	subject, _ := claims["sub"].(string)
	email, _ := claims["email"].(string)
	if subject == "" || email == "" {
		return nil, ErrGoogleTokenInvalid
	}

	verified := false
	switch value := claims["email_verified"].(type) {
	case bool:
		verified = value
	case string:
		verified = strings.EqualFold(value, "true")
	}

	name, _ := claims["name"].(string)
	givenName, _ := claims["given_name"].(string)
	familyName, _ := claims["family_name"].(string)
	picture, _ := claims["picture"].(string)

	return &googleIdentity{
		Subject:       subject,
		Email:         email,
		EmailVerified: verified,
		Name:          name,
		GivenName:     givenName,
		FamilyName:    familyName,
		Picture:       picture,
	}, nil
}

func (v *googleIDTokenVerifier) audienceAllowed(audiences jwt.ClaimStrings) bool {
	for _, tokenAudience := range audiences {
		for _, allowed := range v.audiences {
			if tokenAudience == allowed {
				return true
			}
		}
	}
	return false
}

// googleCertCache keeps Google's signing keys in memory. Keys are refreshed
// when they expire or when a token references a key id we do not know yet.
type googleCertCache struct {
	url    string
	client *http.Client

	mu        sync.RWMutex
	keys      map[string]*rsa.PublicKey
	expiresAt time.Time

	refreshMu   sync.Mutex
	lastRefresh time.Time
}

func newGoogleCertCache(url string) *googleCertCache {
	return &googleCertCache{
		url:    url,
		client: &http.Client{Timeout: 10 * time.Second},
		keys:   map[string]*rsa.PublicKey{},
	}
}

func (c *googleCertCache) key(ctx context.Context, kid string) (*rsa.PublicKey, error) {
	if key, ok := c.lookup(kid); ok && c.isFresh() {
		return key, nil
	}

	refreshErr := c.refresh(ctx, kid)

	// Even when the refresh failed, an already cached key can still verify
	// tokens until Google actually rotates it.
	if key, ok := c.lookup(kid); ok {
		return key, nil
	}
	if refreshErr != nil {
		return nil, refreshErr
	}
	return nil, fmt.Errorf("google signing key %q not found", kid)
}

func (c *googleCertCache) lookup(kid string) (*rsa.PublicKey, bool) {
	c.mu.RLock()
	defer c.mu.RUnlock()
	key, ok := c.keys[kid]
	return key, ok
}

func (c *googleCertCache) isFresh() bool {
	c.mu.RLock()
	defer c.mu.RUnlock()
	return time.Now().Before(c.expiresAt)
}

type googleJWK struct {
	Kid string `json:"kid"`
	Kty string `json:"kty"`
	Use string `json:"use"`
	N   string `json:"n"`
	E   string `json:"e"`
}

type googleJWKS struct {
	Keys []googleJWK `json:"keys"`
}

func (c *googleCertCache) refresh(ctx context.Context, kid string) error {
	c.refreshMu.Lock()
	defer c.refreshMu.Unlock()

	// If another caller refreshed while we were waiting, reuse the result.
	if _, ok := c.lookup(kid); ok && c.isFresh() {
		return nil
	}

	// Bound refreshes triggered by bogus key ids: at most one per 30 seconds
	// unless the cached keys have actually expired.
	c.mu.RLock()
	expired := time.Now().After(c.expiresAt)
	c.mu.RUnlock()
	if !expired && time.Since(c.lastRefresh) < 30*time.Second {
		return nil
	}

	req, err := http.NewRequestWithContext(ctx, http.MethodGet, c.url, nil)
	if err != nil {
		return err
	}
	req.Header.Set("Accept", "application/json")

	resp, err := c.client.Do(req)
	if err != nil {
		return fmt.Errorf("failed to fetch Google signing keys: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("Google signing keys endpoint returned %d", resp.StatusCode)
	}

	var payload googleJWKS
	if err := json.NewDecoder(resp.Body).Decode(&payload); err != nil {
		return fmt.Errorf("failed to decode Google signing keys: %w", err)
	}

	keys := make(map[string]*rsa.PublicKey, len(payload.Keys))
	for _, jwk := range payload.Keys {
		if jwk.Kid == "" || jwk.Kty != "RSA" {
			continue
		}
		if jwk.Use != "" && jwk.Use != "sig" {
			continue
		}
		key, err := parseRSAPublicKey(jwk.N, jwk.E)
		if err != nil {
			continue
		}
		keys[jwk.Kid] = key
	}
	if len(keys) == 0 {
		return errors.New("Google signing keys response was empty")
	}

	ttl := cacheMaxAge(resp.Header.Get("Cache-Control"))
	c.mu.Lock()
	c.keys = keys
	c.expiresAt = time.Now().Add(ttl)
	c.lastRefresh = time.Now()
	c.mu.Unlock()
	return nil
}

func parseRSAPublicKey(encodedN, encodedE string) (*rsa.PublicKey, error) {
	nBytes, err := base64.RawURLEncoding.DecodeString(encodedN)
	if err != nil {
		return nil, err
	}
	eBytes, err := base64.RawURLEncoding.DecodeString(encodedE)
	if err != nil {
		return nil, err
	}
	if len(nBytes) == 0 || len(eBytes) == 0 {
		return nil, errors.New("invalid RSA key")
	}

	exponent := 0
	for _, b := range eBytes {
		exponent = exponent<<8 + int(b)
	}
	if exponent < 2 {
		return nil, errors.New("invalid RSA exponent")
	}

	return &rsa.PublicKey{
		N: new(big.Int).SetBytes(nBytes),
		E: exponent,
	}, nil
}

// cacheMaxAge extracts the max-age directive from a Cache-Control header.
// Google normally serves a multi-hour TTL; one hour is a safe fallback.
func cacheMaxAge(header string) time.Duration {
	const fallback = time.Hour
	for _, directive := range strings.Split(header, ",") {
		directive = strings.TrimSpace(directive)
		if !strings.HasPrefix(strings.ToLower(directive), "max-age=") {
			continue
		}
		seconds, err := strconv.Atoi(strings.TrimSpace(directive[len("max-age="):]))
		if err != nil || seconds <= 0 {
			return fallback
		}
		return time.Duration(seconds) * time.Second
	}
	return fallback
}
