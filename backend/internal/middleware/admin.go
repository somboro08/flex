package middleware

import (
	"crypto/sha256"
	"crypto/subtle"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/somboro08/flex-api/internal/config"
	"github.com/somboro08/flex-api/pkg/response"
)

// AdminAuthMiddleware protects the administration surface. The admin panel is
// a plain static page, so HTTP Basic Auth is the simplest flow that also works
// from a browser (the browser replays the credentials on same-origin API
// calls). Automation can use X-Admin-Token or a Bearer token instead.
type AdminAuthMiddleware struct {
	username string
	password string
	token    string
}

func NewAdminAuthMiddleware(cfg config.AdminConfig) *AdminAuthMiddleware {
	return &AdminAuthMiddleware{
		username: strings.TrimSpace(cfg.Username),
		password: cfg.Password,
		token:    strings.TrimSpace(cfg.Token),
	}
}

// Enabled reports whether at least one credential set was configured.
func (m *AdminAuthMiddleware) Enabled() bool {
	hasBasic := m.username != "" && m.password != ""
	hasToken := m.token != ""
	return hasBasic || hasToken
}

func (m *AdminAuthMiddleware) RequireAdmin() gin.HandlerFunc {
	return func(c *gin.Context) {
		// Fail closed: an unconfigured admin surface must never be reachable.
		if !m.Enabled() {
			response.Error(c, http.StatusServiceUnavailable, "ADMIN_NOT_CONFIGURED",
				"L'accès administrateur n'est pas configuré sur ce serveur.")
			c.Abort()
			return
		}

		// Token authentication (scripts, CI, reverse proxies).
		if m.token != "" {
			provided := strings.TrimSpace(c.GetHeader("X-Admin-Token"))
			if provided == "" {
				if bearer := strings.TrimSpace(c.GetHeader("Authorization")); strings.HasPrefix(bearer, "Bearer ") {
					provided = strings.TrimSpace(strings.TrimPrefix(bearer, "Bearer "))
				}
			}
			if provided != "" && secureEqual(provided, m.token) {
				c.Set("adminAuthenticated", true)
				c.Next()
				return
			}
		}

		// HTTP Basic authentication (browser admin panel).
		if m.username != "" && m.password != "" {
			user, pass, ok := c.Request.BasicAuth()
			if ok && secureEqual(user, m.username) && secureEqual(pass, m.password) {
				c.Set("adminAuthenticated", true)
				c.Next()
				return
			}
		}

		c.Header("WWW-Authenticate", `Basic realm="Flex Admin", charset="UTF-8"`)
		response.Unauthorized(c, "Authentification administrateur requise")
		c.Abort()
	}
}

// secureEqual compares two secrets without leaking their content through
// timing. Hashing first also hides their lengths.
func secureEqual(a, b string) bool {
	ha := sha256.Sum256([]byte(a))
	hb := sha256.Sum256([]byte(b))
	return subtle.ConstantTimeCompare(ha[:], hb[:]) == 1
}
