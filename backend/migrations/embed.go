// Package migrations embeds the SQL migration files so the API server can
// apply them automatically at startup. Render runs the compiled binary
// directly (./app), so there is no separate migration step in production.
package migrations

import "embed"

// Files contains every up/down migration. The golang-migrate iofs source
// understands the "<version>_<name>.up.sql" / ".down.sql" naming convention.
//
//go:embed *.sql
var Files embed.FS
