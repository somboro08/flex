package main

import (
	"fmt"
	"os"
	"os/signal"
	"syscall"

	"github.com/rs/zerolog"
	"github.com/rs/zerolog/log"
	"github.com/somboro08/flex-api/internal/config"
	"github.com/somboro08/flex-api/internal/database"
	"github.com/somboro08/flex-api/internal/handlers"
)

func main() {
	zerolog.TimeFieldFormat = zerolog.TimeFormatUnix
	log.Logger = log.Output(zerolog.ConsoleWriter{Out: os.Stderr})

	cfg, err := config.Load()
	if err != nil {
		log.Fatal().Err(err).Msg("Failed to load configuration")
	}

	zerolog.SetGlobalLevel(cfg.LogLevelZero())

	log.Info().Str("environment", cfg.Server.Environment).Str("public_api_url", cfg.Server.PublicURL).Msg("Flex API starting")

	db, err := database.NewPostgres(cfg.Database)
	if err != nil {
		log.Fatal().Err(err).Msg("Failed to connect to database")
	}

	// Render starts ./app directly, so migrations run here. A failure is
	// logged but does not prevent the API from starting.
	sqlDB, err := db.DB()
	if err != nil {
		log.Fatal().Err(err).Msg("Failed to get database handle")
	}
	if err := database.Migrate(sqlDB, cfg.Database.URL); err != nil {
		log.Error().Err(err).Msg("Database migrations failed; the API will start with the current schema")
	}

	rdb, err := database.NewRedis(cfg.Redis)
	if err != nil {
		log.Warn().Err(err).Msg("Redis not available, continuing without it")
		rdb = nil
	}

	h := handlers.NewHandlers(db, rdb, cfg)
	router := handlers.SetupRouter(h, cfg, db, rdb)

	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGINT, syscall.SIGTERM)

	go func() {
		addr := fmt.Sprintf("%s:%s", cfg.Server.Host, cfg.Server.Port)
		log.Info().Str("address", addr).Msg("Server listening")
		if err := router.Run(addr); err != nil {
			log.Fatal().Err(err).Msg("Server failed to start")
		}
	}()

	<-quit
	log.Info().Msg("Shutting down server...")
}
