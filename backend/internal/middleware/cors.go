package middleware

import (
	"net/url"
	"strings"

	"github.com/gin-contrib/cors"
	"github.com/gin-gonic/gin"
)

// NewCORSConfig only allows explicitly configured origins.
// An empty allow-list is never interpreted as "allow every origin".
// Localhost / 127.0.0.1 / ngrok origins remain available for local
// development and mobile testing against a tunnel.
func NewCORSConfig(allowedOrigins []string) gin.HandlerFunc {
	origins := NormalizeOrigins(allowedOrigins)

	cfg := cors.Config{
		AllowOriginFunc: func(origin string) bool {
			return OriginAllowed(origin, origins)
		},
		AllowMethods:     []string{"GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS"},
		AllowHeaders:     []string{"Origin", "Content-Type", "Accept", "Authorization", "X-API-Key", "X-Admin-Token", "X-Requested-With", "ngrok-skip-browser-warning"},
		ExposeHeaders:    []string{"Content-Length", "X-RateLimit-Limit", "X-RateLimit-Remaining", "Retry-After"},
		AllowCredentials: true,
		MaxAge:           86400,
	}

	return cors.New(cfg)
}

// NormalizeOrigins trims empty entries from the configured allow-list.
func NormalizeOrigins(allowedOrigins []string) []string {
	origins := make([]string, 0, len(allowedOrigins))
	for _, origin := range allowedOrigins {
		if normalized := strings.TrimSpace(origin); normalized != "" {
			origins = append(origins, normalized)
		}
	}
	return origins
}

// OriginAllowed reports whether an Origin header is trusted. It is shared by
// CORS and the WebSocket handshake so both enforce exactly the same policy.
func OriginAllowed(origin string, allowedOrigins []string) bool {
	if isLocalOrTunnelOrigin(origin) {
		return true
	}
	for _, allowed := range allowedOrigins {
		// A wildcard would be incompatible with credentials. Treat it as a
		// literal value so it can never widen the allow-list.
		if allowed != "*" && strings.EqualFold(allowed, origin) {
			return true
		}
	}
	return false
}

// isLocalOrTunnelOrigin allows development origins without ever matching an
// attacker-controlled host such as "evil-localhost.example.com".
func isLocalOrTunnelOrigin(origin string) bool {
	u, err := url.Parse(origin)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") {
		return false
	}
	host := strings.ToLower(u.Hostname())
	switch host {
	case "localhost", "127.0.0.1", "::1", "10.0.2.2":
		return true
	}
	// Only genuine ngrok hosts are accepted (not "ngrok.attacker.com").
	if strings.HasSuffix(host, ".ngrok-free.app") ||
		strings.HasSuffix(host, ".ngrok-free.dev") ||
		strings.HasSuffix(host, ".ngrok.io") ||
		strings.HasSuffix(host, ".ngrok.app") {
		return true
	}
	return false
}
