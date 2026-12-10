// Package security contains small cryptographic helpers shared by the API.
package security

import (
	"crypto/sha256"
	"encoding/hex"
)

// HashToken returns the hex-encoded SHA-256 digest of a bearer/refresh token.
// Refresh tokens are high-entropy JWTs, so a fast digest is enough: an
// attacker who steals the database cannot replay the stored value because the
// original token cannot be recovered from its hash.
func HashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}
