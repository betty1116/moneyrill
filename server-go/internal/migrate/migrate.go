// Package migrate applies the numbered SQL migrations (server/db/migrations), exactly as server/db/migrate.ts does:
// same schema_migrations table, same sha256 checksums, same advisory lock, same environment checks. A database
// migrated by the Node server is recognised as up to date, and the other way round.
package migrate

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io/fs"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/betty1116/moneyrill/server-go/internal/applog"
)

var pattern = regexp.MustCompile(`^(\d{3})_[a-z0-9_]+\.sql$`)

// Order keeps the .sql names, sorted, and checks they are numbered 001, 002, ... without gaps.
func Order(names []string) ([]string, error) {
	var files []string
	for _, n := range names {
		if strings.HasSuffix(n, ".sql") {
			files = append(files, n)
		}
	}
	sort.Strings(files)
	for i, name := range files {
		m := pattern.FindStringSubmatch(name)
		if m == nil {
			return nil, fmt.Errorf("Invalid migration file name: %s", name)
		}
		if n, _ := strconv.Atoi(m[1]); n != i+1 {
			return nil, fmt.Errorf("Migrations must be numbered 001, 002, ... without gaps (found %s)", name)
		}
	}
	return files, nil
}

// Checksum is the sha256 hex of the file text.
func Checksum(sql string) string {
	sum := sha256.Sum256([]byte(sql))
	return hex.EncodeToString(sum[:])
}

// Run applies pending migrations from dir inside one transaction, then confirms the database belongs to
// plaidEnv ("sandbox" or "production"). Applied migrations are never re-run, and editing one is refused.
func Run(ctx context.Context, pool *pgxpool.Pool, files fs.FS, dir, plaidEnv string, production bool) (err error) {
	entries, err := fs.ReadDir(files, dir)
	if err != nil {
		return err
	}
	var names []string
	for _, e := range entries {
		names = append(names, e.Name())
	}
	ordered, err := Order(names)
	if err != nil {
		return err
	}
	tx, err := pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() {
		if err != nil {
			_ = tx.Rollback(ctx)
		}
	}()
	if _, err = tx.Exec(ctx, "SELECT pg_advisory_xact_lock(931879)"); err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, `CREATE TABLE IF NOT EXISTS schema_migrations (
      version text PRIMARY KEY, checksum text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())`); err != nil {
		return err
	}
	applied := map[string]string{}
	rows, err := tx.Query(ctx, "SELECT version, checksum FROM schema_migrations")
	if err != nil {
		return err
	}
	for rows.Next() {
		var v, c string
		if err = rows.Scan(&v, &c); err != nil {
			return err
		}
		applied[v] = c
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	for _, name := range ordered {
		b, rerr := fs.ReadFile(files, dir+"/"+name)
		if rerr != nil {
			return rerr
		}
		sql := string(b)
		sum := Checksum(sql)
		if prev, ok := applied[name]; ok {
			if prev != sum {
				return fmt.Errorf("Migration %s was changed after it was applied; add a new one", name)
			}
			continue
		}
		// No arguments: simple protocol, so a file may hold many statements (and $$ bodies).
		if _, err = tx.Exec(ctx, sql); err != nil {
			return fmt.Errorf("migration %s: %w", name, err)
		}
		if _, err = tx.Exec(ctx, "INSERT INTO schema_migrations(version, checksum) VALUES($1,$2)", name, sum); err != nil {
			return err
		}
		applog.Info("db.migration_applied", applog.Fields{"version": name})
	}
	var saved *string
	switch e := tx.QueryRow(ctx, "SELECT value #>> '{}' FROM settings WHERE key='environment'").Scan(&saved); {
	case errors.Is(e, pgx.ErrNoRows):
	case e != nil:
		return e
	}
	if saved != nil && *saved != plaidEnv {
		return errors.New("Database belongs to a different environment; refusing to start")
	}
	var mixed, demo bool
	if err = tx.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM connections WHERE environment<>$1)", plaidEnv).Scan(&mixed); err != nil {
		return err
	}
	if production {
		if err = tx.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM accounts WHERE source IN ('simulated','plaid_sandbox'))").Scan(&demo); err != nil {
			return err
		}
	}
	if mixed || demo {
		return errors.New("Database contains data from a different environment; refusing to start")
	}
	if _, err = tx.Exec(ctx, "INSERT INTO settings(key,value) VALUES('environment', to_jsonb($1::text)) ON CONFLICT DO NOTHING", plaidEnv); err != nil {
		return err
	}
	return tx.Commit(ctx)
}
