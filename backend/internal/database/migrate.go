package database

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/jackc/pgx/v5/pgxpool"
)

// RunMigrations applies every *.sql file in dir, in lexical filename order,
// exactly once. Applied filenames are tracked in schema_migrations. It is safe
// to call on every boot.
//
// Each file is executed through the PostgreSQL simple query protocol
// (PgConn().Exec), so a single file may contain multiple statements — the
// recovered migrations (003, 005-010) and the reconstructed core schema all
// rely on that.
//
// encryptionKey is exposed to each file as the session setting
// valerion.encryption_key (migration 014 encrypts existing columns with it) and
// cleared before the connection returns to the pool.
func RunMigrations(ctx context.Context, pool *pgxpool.Pool, dir, encryptionKey string) error {
	if _, err := pool.Exec(ctx, `
		CREATE TABLE IF NOT EXISTS schema_migrations (
			version    TEXT PRIMARY KEY,
			applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
		)`); err != nil {
		return fmt.Errorf("ensure schema_migrations: %w", err)
	}

	entries, err := os.ReadDir(dir)
	if err != nil {
		return fmt.Errorf("read migrations dir %q: %w", dir, err)
	}

	var files []string
	for _, e := range entries {
		if !e.IsDir() && strings.HasSuffix(e.Name(), ".sql") {
			files = append(files, e.Name())
		}
	}
	sort.Strings(files)

	for _, name := range files {
		var applied bool
		if err := pool.QueryRow(ctx,
			`SELECT EXISTS(SELECT 1 FROM schema_migrations WHERE version = $1)`, name,
		).Scan(&applied); err != nil {
			return fmt.Errorf("check migration %s: %w", name, err)
		}
		if applied {
			continue
		}

		sqlBytes, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			return fmt.Errorf("read migration %s: %w", name, err)
		}

		conn, err := pool.Acquire(ctx)
		if err != nil {
			return fmt.Errorf("acquire conn for migration %s: %w", name, err)
		}
		if _, err := conn.Exec(ctx,
			`SELECT set_config('valerion.encryption_key', $1, false)`, encryptionKey,
		); err != nil {
			conn.Release()
			return fmt.Errorf("set encryption key for migration %s: %w", name, err)
		}
		mrr := conn.Conn().PgConn().Exec(ctx, string(sqlBytes))
		_, execErr := mrr.ReadAll()
		if _, err := conn.Exec(ctx, `RESET valerion.encryption_key`); err != nil {
			// Never hand a connection that may still hold the key back to the pool.
			_ = conn.Conn().Close(ctx)
		}
		conn.Release()
		if execErr != nil {
			return fmt.Errorf("apply migration %s: %w", name, execErr)
		}

		if _, err := pool.Exec(ctx,
			`INSERT INTO schema_migrations (version) VALUES ($1)`, name,
		); err != nil {
			return fmt.Errorf("record migration %s: %w", name, err)
		}
	}

	return nil
}
