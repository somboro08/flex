package services

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"math/big"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v5"
)

func TestGoogleIDTokenVerifierAcceptsValidToken(t *testing.T) {
	fixture := newGoogleTokenFixture(t)

	identity, err := fixture.verifier.Verify(context.Background(), fixture.token(t, jwt.MapClaims{
		"iss":            googleIssuerLong,
		"aud":            fixture.clientID,
		"sub":            "1234567890",
		"email":          "Test@Example.com",
		"email_verified": true,
		"name":           "Ada Lovelace",
		"given_name":     "Ada",
		"family_name":    "Lovelace",
		"picture":        "https://example.com/ada.png",
		"exp":            time.Now().Add(time.Hour).Unix(),
		"iat":            time.Now().Unix(),
	}))
	if err != nil {
		t.Fatalf("Verify() returned an error: %v", err)
	}

	if identity.Subject != "1234567890" {
		t.Errorf("Subject = %q, want 1234567890", identity.Subject)
	}
	if identity.Email != "Test@Example.com" {
		t.Errorf("Email = %q", identity.Email)
	}
	if !identity.EmailVerified {
		t.Error("EmailVerified = false, want true")
	}
	if identity.GivenName != "Ada" || identity.FamilyName != "Lovelace" {
		t.Errorf("names = %q / %q", identity.GivenName, identity.FamilyName)
	}
	if identity.Picture != "https://example.com/ada.png" {
		t.Errorf("Picture = %q", identity.Picture)
	}
}

func TestGoogleIDTokenVerifierRejectsWrongAudience(t *testing.T) {
	fixture := newGoogleTokenFixture(t)

	_, err := fixture.verifier.Verify(context.Background(), fixture.token(t, jwt.MapClaims{
		"iss":            googleIssuerLong,
		"aud":            "another-client-id",
		"sub":            "1234567890",
		"email":          "test@example.com",
		"email_verified": true,
		"exp":            time.Now().Add(time.Hour).Unix(),
	}))
	if !errors.Is(err, ErrGoogleTokenInvalid) {
		t.Fatalf("Verify() error = %v, want ErrGoogleTokenInvalid", err)
	}
}

func TestGoogleIDTokenVerifierRejectsExpiredToken(t *testing.T) {
	fixture := newGoogleTokenFixture(t)

	_, err := fixture.verifier.Verify(context.Background(), fixture.token(t, jwt.MapClaims{
		"iss":            googleIssuerLong,
		"aud":            fixture.clientID,
		"sub":            "1234567890",
		"email":          "test@example.com",
		"email_verified": true,
		"exp":            time.Now().Add(-time.Minute).Unix(),
	}))
	if !errors.Is(err, ErrGoogleTokenInvalid) {
		t.Fatalf("Verify() error = %v, want ErrGoogleTokenInvalid", err)
	}
}

func TestGoogleIDTokenVerifierRequiresConfiguration(t *testing.T) {
	verifier := newGoogleIDTokenVerifierWithURL("", "http://127.0.0.1:1/certs")

	_, err := verifier.Verify(context.Background(), "token")
	if !errors.Is(err, ErrGoogleNotConfigured) {
		t.Fatalf("Verify() error = %v, want ErrGoogleNotConfigured", err)
	}
}

func TestGoogleDisplayNames(t *testing.T) {
	tests := []struct {
		name   string
		input  googleIdentity
		prenom string
		nom    string
	}{
		{
			name:   "given and family",
			input:  googleIdentity{GivenName: "Ada", FamilyName: "Lovelace"},
			prenom: "Ada",
			nom:    "Lovelace",
		},
		{
			name:   "fallback to full name",
			input:  googleIdentity{Name: "Grace Brewster Hopper"},
			prenom: "Grace",
			nom:    "Brewster Hopper",
		},
		{
			name:   "empty uses defaults",
			input:  googleIdentity{},
			prenom: "Utilisateur",
			nom:    "Flex",
		},
	}

	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			prenom, nom := googleDisplayNames(&test.input)
			if prenom != test.prenom || nom != test.nom {
				t.Errorf("googleDisplayNames() = %q / %q, want %q / %q", prenom, nom, test.prenom, test.nom)
			}
		})
	}
}

func TestCacheMaxAge(t *testing.T) {
	if got := cacheMaxAge("public, max-age=7200"); got != 2*time.Hour {
		t.Errorf("cacheMaxAge() = %v, want 2h", got)
	}
	if got := cacheMaxAge(""); got != time.Hour {
		t.Errorf("cacheMaxAge() = %v, want 1h", got)
	}
	if got := cacheMaxAge("max-age=bogus"); got != time.Hour {
		t.Errorf("cacheMaxAge() = %v, want 1h", got)
	}
}

type googleTokenFixture struct {
	verifier *googleIDTokenVerifier
	clientID string
	key      *rsa.PrivateKey
	kid      string
}

func newGoogleTokenFixture(t *testing.T) *googleTokenFixture {
	t.Helper()

	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatalf("failed to generate RSA key: %v", err)
	}

	const (
		clientID = "test-client-id.apps.googleusercontent.com"
		kid      = "test-key-id"
	)

	jwks := map[string]interface{}{
		"keys": []map[string]string{{
			"kid": kid,
			"kty": "RSA",
			"alg": "RS256",
			"use": "sig",
			"n":   base64.RawURLEncoding.EncodeToString(key.N.Bytes()),
			"e":   base64.RawURLEncoding.EncodeToString(big.NewInt(int64(key.E)).Bytes()),
		}},
	}

	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.Header().Set("Cache-Control", "public, max-age=3600")
		_ = json.NewEncoder(w).Encode(jwks)
	}))
	t.Cleanup(server.Close)

	return &googleTokenFixture{
		verifier: newGoogleIDTokenVerifierWithURL(clientID, server.URL),
		clientID: clientID,
		key:      key,
		kid:      kid,
	}
}

func (f *googleTokenFixture) token(t *testing.T, claims jwt.MapClaims) string {
	t.Helper()

	token := jwt.NewWithClaims(jwt.SigningMethodRS256, claims)
	token.Header["kid"] = f.kid
	signed, err := token.SignedString(f.key)
	if err != nil {
		t.Fatalf("failed to sign token: %v", err)
	}
	return signed
}
