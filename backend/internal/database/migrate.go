package database

import (
	"database/sql"
	"errors"
	"fmt"

	"github.com/golang-migrate/migrate/v4"
	_ "github.com/golang-migrate/migrate/v4/database/postgres"
	"github.com/golang-migrate/migrate/v4/source/iofs"
	"github.com/rs/zerolog/log"

	appmigrations "github.com/somboro08/flex-api/migrations"
)

// Migrate applies the embedded SQL migrations. It uses its own connection
// (opened from databaseURL) so closing the migrator never closes the GORM
// pool passed in sqlDB.
//
// The production database was initialized before migrations were embedded.
// When schema_migrations is missing but the schema already exists, running the
// non-idempotent 001 migration would fail and leave the database dirty. To
// avoid that, the current schema version is detected from the actual tables
// and columns and written as a baseline before migrating.
func Migrate(sqlDB *sql.DB, databaseURL string) error {
	hasRow, err := hasRecordedVersion(sqlDB)
	if err != nil {
		return fmt.Errorf("read migration state: %w", err)
	}

	if !hasRow {
		version, err := detectSchemaVersion(sqlDB)
		if err != nil {
			return fmt.Errorf("detect existing schema version: %w", err)
		}
		if version > 0 {
			if err := recordBaseline(sqlDB, version); err != nil {
				return fmt.Errorf("record migration baseline %d: %w", version, err)
			}
			log.Warn().
				Uint("version", version).
				Msg("existing database schema detected; migration baseline recorded")
		}
	}

	src, err := iofs.New(appmigrations.Files, ".")
	if err != nil {
		return fmt.Errorf("load embedded migrations: %w", err)
	}

	m, err := migrate.NewWithSourceInstance("iofs", src, databaseURL)
	if err != nil {
		return fmt.Errorf("create migrator: %w", err)
	}
	defer func() {
		srcErr, dbErr := m.Close()
		if srcErr != nil || dbErr != nil {
			log.Warn().
				AnErr("source", srcErr).
				AnErr("database", dbErr).
				Msg("failed to close migrator")
		}
	}()

	upErr := m.Up()
	if upErr != nil && !errors.Is(upErr, migrate.ErrNoChange) {
		log.Error().Err(upErr).Msg("migrations did not fully apply; ensuring critical schema objects")
	}

	// Guarantee the objects required by Google sign-in and push notifications
	// exist even if the version table was inconsistent (partial/dirty state).
	if err := ensureCriticalSchema(sqlDB); err != nil {
		if upErr != nil {
			return fmt.Errorf("apply migrations: %v; ensure critical schema: %w", upErr, err)
		}
		return fmt.Errorf("ensure critical schema: %w", err)
	}

	if upErr != nil && !errors.Is(upErr, migrate.ErrNoChange) {
		return fmt.Errorf("apply migrations: %w", upErr)
	}

	version, dirty, err := m.Version()
	if err != nil && !errors.Is(err, migrate.ErrNilVersion) {
		return fmt.Errorf("read migration version: %w", err)
	}
	log.Info().
		Uint("version", version).
		Bool("dirty", dirty).
		Msg("database migrations up to date")

	return nil
}

func hasRecordedVersion(sqlDB *sql.DB) (bool, error) {
	exists, err := tableExists(sqlDB, "schema_migrations")
	if err != nil {
		return false, err
	}
	if !exists {
		return false, nil
	}

	var count int
	if err := sqlDB.QueryRow(`SELECT COUNT(1) FROM schema_migrations`).Scan(&count); err != nil {
		return false, err
	}
	return count > 0, nil
}

// recordBaseline creates schema_migrations when needed and stores version as
// already applied, so Up() starts at the next migration.
func recordBaseline(sqlDB *sql.DB, version uint) error {
	_, err := sqlDB.Exec(`CREATE TABLE IF NOT EXISTS schema_migrations (
		version bigint not null primary key,
		dirty boolean not null
	)`)
	if err != nil {
		return err
	}

	_, err = sqlDB.Exec(
		`INSERT INTO schema_migrations (version, dirty) VALUES ($1, false)
		 ON CONFLICT (version) DO UPDATE SET dirty = false`,
		version,
	)
	return err
}

// detectSchemaVersion walks the known migrations in order and returns the
// highest one whose effects are present. It returns 0 for an empty database.
func detectSchemaVersion(sqlDB *sql.DB) (uint, error) {
	hasUsers, err := tableExists(sqlDB, "users")
	if err != nil || !hasUsers {
		return 0, err
	}

	version := uint(1)
	checks := []struct {
		version uint
		check   func() (bool, error)
	}{
		{2, func() (bool, error) { return tableExists(sqlDB, "visits") }},
		{3, func() (bool, error) { return tableExists(sqlDB, "messages") }},
		{4, func() (bool, error) { return columnExists(sqlDB, "listings", "type_logement") }},
		{5, func() (bool, error) { return tableExists(sqlDB, "rentals") }},
		{6, func() (bool, error) { return columnExists(sqlDB, "notifications", "ref_id") }},
		{7, func() (bool, error) { return columnIsTextArray(sqlDB, "users", "favorites") }},
		{8, func() (bool, error) { return columnIsNullable(sqlDB, "users", "telephone") }},
		{9, func() (bool, error) { return columnExists(sqlDB, "users", "google_sub") }},
		{10, func() (bool, error) { return tableExists(sqlDB, "device_tokens") }},
		{11, func() (bool, error) { return tableExists(sqlDB, "app_messages") }},
		{12, func() (bool, error) { return columnExists(sqlDB, "notifications", "push_sent_at") }},
	}

	for _, c := range checks {
		ok, err := c.check()
		if err != nil {
			return version, err
		}
		if !ok {
			break
		}
		version = c.version
	}
	return version, nil
}

func tableExists(sqlDB *sql.DB, name string) (bool, error) {
	var count int
	err := sqlDB.QueryRow(
		`SELECT COUNT(1) FROM information_schema.tables
		 WHERE table_schema = 'public' AND table_name = $1`,
		name,
	).Scan(&count)
	return count > 0, err
}

func columnExists(sqlDB *sql.DB, table, column string) (bool, error) {
	var count int
	err := sqlDB.QueryRow(
		`SELECT COUNT(1) FROM information_schema.columns
		 WHERE table_schema = 'public' AND table_name = $1 AND column_name = $2`,
		table, column,
	).Scan(&count)
	return count > 0, err
}

func columnIsTextArray(sqlDB *sql.DB, table, column string) (bool, error) {
	var udt string
	err := sqlDB.QueryRow(
		`SELECT udt_name FROM information_schema.columns
		 WHERE table_schema = 'public' AND table_name = $1 AND column_name = $2`,
		table, column,
	).Scan(&udt)
	return udt == "_text", err
}

func columnIsNullable(sqlDB *sql.DB, table, column string) (bool, error) {
	var nullable string
	err := sqlDB.QueryRow(
		`SELECT is_nullable FROM information_schema.columns
		 WHERE table_schema = 'public' AND table_name = $1 AND column_name = $2`,
		table, column,
	).Scan(&nullable)
	return nullable == "YES", err
}

// ensureCriticalSchema is intentionally idempotent and mirrors 009/010/012/013. It
// makes the deployment self-healing if a previous migration attempt failed
// midway or if the version table does not match the actual schema.
func ensureCriticalSchema(sqlDB *sql.DB) error {
	statements := []string{
		`ALTER TABLE users ADD COLUMN IF NOT EXISTS google_sub VARCHAR(255)`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_users_google_sub
		 ON users (google_sub) WHERE google_sub IS NOT NULL`,
		`CREATE TABLE IF NOT EXISTS device_tokens (
			id          UUID PRIMARY KEY DEFAULT uuid_generate_v4(),
			user_id     UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
			token       TEXT NOT NULL,
			platform    VARCHAR(20) NOT NULL DEFAULT 'android',
			created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
			updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW()
		)`,
		`CREATE UNIQUE INDEX IF NOT EXISTS idx_device_tokens_token ON device_tokens (token)`,
		`CREATE INDEX IF NOT EXISTS idx_device_tokens_user_id ON device_tokens (user_id)`,
		`ALTER TABLE notifications ADD COLUMN IF NOT EXISTS push_sent_at TIMESTAMPTZ`,
		`CREATE INDEX IF NOT EXISTS idx_notifications_pending_push
		 ON notifications (user_id, created_at DESC)
		 WHERE push_sent_at IS NULL AND is_read = FALSE`,
		`CREATE INDEX IF NOT EXISTS idx_sessions_refresh_token ON sessions(refresh_token)`,
		`UPDATE users SET refresh_token = NULL WHERE refresh_token IS NOT NULL`,
	}

	for _, statement := range statements {
		if _, err := sqlDB.Exec(statement); err != nil {
			return err
		}
	}
	return nil
}
