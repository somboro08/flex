package config

import (
	"fmt"
	"net/url"
	"strings"
	"time"

	"github.com/rs/zerolog"
	"github.com/spf13/viper"
)

type Config struct {
	Server     ServerConfig
	Database   DatabaseConfig
	Redis      RedisConfig
	JWT        JWTConfig
	Email      EmailConfig
	SMS        SMSConfig
	Google     GoogleConfig
	Firebase   FirebaseConfig
	Upload     UploadConfig
	RateLimit  RateLimitConfig
	CORS       CORSConfig
	Momo       MomoConfig
	Cloudinary CloudinaryConfig
	Admin      AdminConfig
	Payment    PaymentConfig
}

// AdminConfig holds the credentials that protect /admin and /api/v1/admin/*.
// At least one of (Username+Password) or Token must be configured; otherwise
// the admin surface fails closed with a 503.
type AdminConfig struct {
	Username string
	Password string
	Token    string
}

// PaymentConfig controls the payment provider integration. Simulation is only
// allowed when explicitly enabled, never by default in production.
type PaymentConfig struct {
	WebhookSecret string
	Simulation    bool
}

type ServerConfig struct {
	PublicURL   string
	Port        string
	Host        string
	Environment string
	LogLevel    string
}

type DatabaseConfig struct {
	URL             string
	MaxOpenConns    int
	MaxIdleConns    int
	ConnMaxLifetime time.Duration
	// PrepareStmt enables GORM's prepared statement cache. Leave it off with
	// connection poolers (Supabase/Supavisor, PgBouncer) because they reuse
	// server connections whose prepared statements survive and collide on the
	// deterministic stmt_<hash> names (SQLSTATE 42P05).
	PrepareStmt bool
}

type RedisConfig struct {
	URL      string
	Password string
}

type JWTConfig struct {
	AccessSecret  string
	RefreshSecret string
	AccessExpiry  time.Duration
	RefreshExpiry time.Duration
	Issuer        string
}

type EmailConfig struct {
	SMTPHost    string
	SMTPPort    int
	Username    string
	Password    string
	FromAddress string
	// Resend API key (https://resend.com). When set, emails are sent via
	// the Resend API (https://resend.com/docs/api) instead of SMTP.
	// If both Resend key and SMTP are configured, Resend takes priority.
	ResendAPIKey string
}

type SMSConfig struct {
	TwilioAccountSID string
	TwilioAuthToken  string
	TwilioPhone      string
}

type GoogleConfig struct {
	ClientID string
}

// FirebaseConfig holds the service-account JSON used for FCM HTTP v1 push.
// It can be either the JSON content or a path to the JSON file. When empty,
// push notifications are disabled and the API still works normally.
type FirebaseConfig struct {
	CredentialsJSON string
}

type UploadConfig struct {
	Dir string
}

type RateLimitConfig struct {
	Requests int
	Window   time.Duration
}

type CORSConfig struct {
	AllowedOrigins []string
}

type MomoConfig struct {
	APIKey      string
	APISecret   string
	Environment string
}

type CloudinaryConfig struct {
	CloudName string
	APIKey    string
	APISecret string
}

func Load() (*Config, error) {
	v := viper.New()

	v.SetConfigFile(".env")
	v.SetConfigType("env")
	v.AddConfigPath(".")
	v.AddConfigPath("..")

	v.AutomaticEnv()

	_ = v.ReadInConfig()

	cfg := &Config{
		Server: ServerConfig{
			PublicURL:   v.GetString("API_PUBLIC_URL"),
			Port:        v.GetString("SERVER_PORT"),
			Host:        v.GetString("SERVER_HOST"),
			Environment: v.GetString("ENVIRONMENT"),
			LogLevel:    v.GetString("LOG_LEVEL"),
		},
		Database: DatabaseConfig{
			// Trimmed because a trailing newline pasted from the dashboard
			// makes net/url reject the DSN with "invalid control character".
			URL:             strings.TrimSpace(v.GetString("DATABASE_URL")),
			MaxOpenConns:    v.GetInt("DATABASE_MAX_OPEN_CONNS"),
			MaxIdleConns:    v.GetInt("DATABASE_MAX_IDLE_CONNS"),
			ConnMaxLifetime: time.Duration(v.GetInt("DATABASE_CONN_MAX_LIFETIME")) * time.Second,
			PrepareStmt:     v.GetBool("DATABASE_PREPARE_STMT"),
		},
		Redis: RedisConfig{
			URL:      v.GetString("REDIS_URL"),
			Password: v.GetString("REDIS_PASSWORD"),
		},
		JWT: parseJWTConfig(v),
		Email: EmailConfig{
			SMTPHost:     v.GetString("SMTP_HOST"),
			SMTPPort:     v.GetInt("SMTP_PORT"),
			Username:     v.GetString("SMTP_USERNAME"),
			Password:     v.GetString("SMTP_PASSWORD"),
			FromAddress:  v.GetString("EMAIL_FROM"),
			ResendAPIKey: v.GetString("RESEND_API_KEY"),
		},
		SMS: SMSConfig{
			TwilioAccountSID: v.GetString("TWILIO_ACCOUNT_SID"),
			TwilioAuthToken:  v.GetString("TWILIO_AUTH_TOKEN"),
			TwilioPhone:      v.GetString("TWILIO_PHONE_NUMBER"),
		},
		Google: GoogleConfig{
			ClientID: v.GetString("GOOGLE_CLIENT_ID"),
		},
		Firebase: FirebaseConfig{
			CredentialsJSON: v.GetString("FIREBASE_CREDENTIALS_JSON"),
		},
		Upload: UploadConfig{
			Dir: v.GetString("UPLOAD_DIR"),
		},
		RateLimit: RateLimitConfig{
			Requests: v.GetInt("RATE_LIMIT_REQUESTS"),
			Window:   time.Duration(v.GetInt("RATE_LIMIT_WINDOW")) * time.Second,
		},
		CORS: CORSConfig{
			AllowedOrigins: v.GetStringSlice("CORS_ALLOWED_ORIGINS"),
		},
		Momo: MomoConfig{
			APIKey:      v.GetString("MTN_MOMO_API_KEY"),
			APISecret:   v.GetString("MTN_MOMO_API_SECRET"),
			Environment: v.GetString("MTN_MOMO_ENVIRONMENT"),
		},
		Cloudinary: CloudinaryConfig{
			CloudName: v.GetString("CLOUDINARY_CLOUD_NAME"),
			APIKey:    v.GetString("CLOUDINARY_API_KEY"),
			APISecret: v.GetString("CLOUDINARY_API_SECRET"),
		},
		Admin: AdminConfig{
			Username: v.GetString("ADMIN_USERNAME"),
			Password: v.GetString("ADMIN_PASSWORD"),
			Token:    v.GetString("ADMIN_API_TOKEN"),
		},
		Payment: PaymentConfig{
			WebhookSecret: v.GetString("PAYMENT_WEBHOOK_SECRET"),
			Simulation:    parsePaymentSimulation(v),
		},
	}

	if err := cfg.validate(); err != nil {
		return nil, fmt.Errorf("invalid config: %w", err)
	}

	return cfg, nil
}

func parseJWTConfig(v *viper.Viper) JWTConfig {
	accessExpiry, err := time.ParseDuration(v.GetString("JWT_ACCESS_EXPIRY"))
	if err != nil {
		accessExpiry = 15 * time.Minute
	}
	refreshExpiry, err := time.ParseDuration(v.GetString("JWT_REFRESH_EXPIRY"))
	if err != nil {
		refreshExpiry = 7 * 24 * time.Hour
	}
	return JWTConfig{
		AccessSecret:  v.GetString("JWT_ACCESS_SECRET"),
		RefreshSecret: v.GetString("JWT_REFRESH_SECRET"),
		AccessExpiry:  accessExpiry,
		RefreshExpiry: refreshExpiry,
		Issuer:        v.GetString("JWT_ISSUER"),
	}
}

func (cfg *Config) validate() error {
	if cfg.Server.Port == "" {
		cfg.Server.Port = "8080"
	}
	if cfg.Server.Host == "" {
		cfg.Server.Host = "0.0.0.0"
	}
	if cfg.Server.Environment == "" {
		cfg.Server.Environment = "development"
	}
	if cfg.Server.LogLevel == "" {
		cfg.Server.LogLevel = "debug"
	}
	if len(cfg.CORS.AllowedOrigins) == 0 {
		if cfg.IsProduction() {
			// Never fall back to a wildcard. Same-origin admin panel and the
			// deployed API host keep working; any additional frontend origin
			// must be listed explicitly in CORS_ALLOWED_ORIGINS.
			cfg.CORS.AllowedOrigins = []string{productionOrigin(cfg.Server.PublicURL)}
		} else {
			cfg.CORS.AllowedOrigins = []string{"http://localhost:3000", "http://localhost:8080", "http://localhost:5173"}
		}
	}
	if cfg.IsProduction() {
		for _, origin := range cfg.CORS.AllowedOrigins {
			if strings.TrimSpace(origin) == "*" {
				return fmt.Errorf("CORS_ALLOWED_ORIGINS cannot contain '*' when credentials are allowed")
			}
		}
	}
	if cfg.Database.URL == "" {
		return fmt.Errorf("DATABASE_URL is required")
	}
	if cfg.Database.MaxOpenConns == 0 {
		cfg.Database.MaxOpenConns = 25
	}
	if cfg.Database.MaxIdleConns == 0 {
		cfg.Database.MaxIdleConns = 10
	}
	if cfg.JWT.AccessSecret == "" {
		return fmt.Errorf("JWT_ACCESS_SECRET is required")
	}
	if cfg.JWT.RefreshSecret == "" {
		return fmt.Errorf("JWT_REFRESH_SECRET is required")
	}
	if cfg.IsProduction() {
		if len(cfg.JWT.AccessSecret) < 32 || len(cfg.JWT.RefreshSecret) < 32 {
			return fmt.Errorf("JWT_ACCESS_SECRET and JWT_REFRESH_SECRET must be at least 32 characters in production")
		}
		if cfg.JWT.AccessSecret == cfg.JWT.RefreshSecret {
			return fmt.Errorf("JWT_ACCESS_SECRET and JWT_REFRESH_SECRET must be different")
		}
	}
	if cfg.RateLimit.Requests == 0 {
		cfg.RateLimit.Requests = 100
	}
	if cfg.RateLimit.Window == 0 {
		cfg.RateLimit.Window = 60 * time.Second
	}
	if cfg.Upload.Dir == "" {
		cfg.Upload.Dir = "uploads"
	}
	return nil
}

// productionOrigin derives the scheme+host origin of the deployed API. It is
// used as the safe default CORS origin when CORS_ALLOWED_ORIGINS is unset.
func productionOrigin(publicURL string) string {
	u, err := url.Parse(strings.TrimSpace(publicURL))
	if err == nil && u.Scheme != "" && u.Host != "" {
		return u.Scheme + "://" + u.Host
	}
	return "https://flex-1wlr.onrender.com"
}

// parsePaymentSimulation defaults to true only outside production. An explicit
// PAYMENTS_SIMULATION=true is required to keep the demo payment flow in
// production; otherwise payments stay pending until a verified webhook.
func parsePaymentSimulation(v *viper.Viper) bool {
	if v.IsSet("PAYMENTS_SIMULATION") {
		return v.GetBool("PAYMENTS_SIMULATION")
	}
	return v.GetString("ENVIRONMENT") != "production"
}

// Enabled reports whether at least one admin credential is configured.
func (a AdminConfig) Enabled() bool {
	return (strings.TrimSpace(a.Username) != "" && a.Password != "") || strings.TrimSpace(a.Token) != ""
}

func (cfg *Config) IsProduction() bool {
	return cfg.Server.Environment == "production"
}

func (cfg *Config) LogLevelZero() zerolog.Level {
	switch cfg.Server.LogLevel {
	case "debug":
		return zerolog.DebugLevel
	case "info":
		return zerolog.InfoLevel
	case "warn":
		return zerolog.WarnLevel
	case "error":
		return zerolog.ErrorLevel
	default:
		return zerolog.InfoLevel
	}
}
