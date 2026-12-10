package middleware

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/somboro08/flex-api/internal/config"
)

func adminRequest(t *testing.T, cfg config.AdminConfig, user, pass, header, value string) *httptest.ResponseRecorder {
	t.Helper()
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(NewAdminAuthMiddleware(cfg).RequireAdmin())
	r.GET("/admin", func(c *gin.Context) { c.Status(http.StatusOK) })

	req := httptest.NewRequest(http.MethodGet, "/admin", nil)
	if user != "" || pass != "" {
		req.SetBasicAuth(user, pass)
	}
	if header != "" {
		req.Header.Set(header, value)
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func TestAdminAuthFailsClosedWhenUnconfigured(t *testing.T) {
	w := adminRequest(t, config.AdminConfig{}, "", "", "", "")
	if w.Code != http.StatusServiceUnavailable {
		t.Fatalf("expected 503 when admin is unconfigured, got %d", w.Code)
	}
}

func TestAdminAuthBasic(t *testing.T) {
	cfg := config.AdminConfig{Username: "admin", Password: "strong-password"}

	if w := adminRequest(t, cfg, "admin", "wrong", "", ""); w.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 for wrong password, got %d", w.Code)
	}
	if w := adminRequest(t, cfg, "admin", "strong-password", "", ""); w.Code != http.StatusOK {
		t.Fatalf("expected 200 for valid Basic auth, got %d", w.Code)
	}
}

func TestAdminAuthToken(t *testing.T) {
	cfg := config.AdminConfig{Token: "automation-token"}

	if w := adminRequest(t, cfg, "", "", "X-Admin-Token", "wrong"); w.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 for wrong token, got %d", w.Code)
	}
	if w := adminRequest(t, cfg, "", "", "X-Admin-Token", "automation-token"); w.Code != http.StatusOK {
		t.Fatalf("expected 200 for valid token, got %d", w.Code)
	}
	if w := adminRequest(t, cfg, "", "", "Authorization", "Bearer automation-token"); w.Code != http.StatusOK {
		t.Fatalf("expected 200 for valid bearer token, got %d", w.Code)
	}
}
