// Package migrate applies the numbered SQL migrations (src/server/migrations, or migrations-sqlite for SQLite): the
// schema_migrations table with sha256 checksums, an advisory lock, and the environment checks. A database migrated by
// the earlier Node server is recognised as up to date, and that server accepts one migrated here (rollback).
package migrate

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"regexp"
	"sort"
	"strconv"
	"strings"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/db"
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

// migrations is the folder of d's engine, and the files in it in order.
func migrations(d *db.DB) (dir string, ordered []string, err error) {
	dir = db.Pick(d, "src/server/migrations", "src/server/migrations-sqlite")
	entries, err := fs.ReadDir(moneyrill.Migrations, dir)
	if err != nil {
		return "", nil, err
	}
	var names []string
	for _, e := range entries {
		names = append(names, e.Name())
	}
	ordered, err = Order(names)
	return dir, ordered, err
}

// Pending is the migrations Run would apply to a database that has some already; none for a new, empty one. It changes nothing.
func Pending(ctx context.Context, d *db.DB) ([]string, error) {
	if exists, err := db.TableExists(ctx, d, "schema_migrations"); err != nil || !exists {
		return nil, err
	}
	_, ordered, err := migrations(d)
	if err != nil {
		return nil, err
	}
	rows, err := d.Query(ctx, "SELECT version FROM schema_migrations")
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	applied := map[string]bool{}
	for rows.Next() {
		var v string
		if err := rows.Scan(&v); err != nil {
			return nil, err
		}
		applied[v] = true
	}
	if err := rows.Err(); err != nil || len(applied) == 0 {
		return nil, err
	}
	var pending []string
	for _, name := range ordered {
		if !applied[name] {
			pending = append(pending, name)
		}
	}
	return pending, nil
}

// Run applies the pending migrations of d's engine inside one transaction, then confirms the database belongs to
// plaidEnv ("sandbox" or "production"). Applied migrations are never re-run, and editing one is refused.
func Run(ctx context.Context, d *db.DB, plaidEnv string, production bool) error {
	files := moneyrill.Migrations
	dir, ordered, err := migrations(d)
	if err != nil {
		return err
	}
	return d.Tx(ctx, func(tx *db.Tx) error { return run(ctx, tx, files, dir, ordered, plaidEnv, production) })
}

func run(ctx context.Context, tx *db.Tx, files fs.FS, dir string, ordered []string, plaidEnv string, production bool) error {
	if err := tx.Lock(ctx, db.LockMigrate); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, db.Pick(tx, `CREATE TABLE IF NOT EXISTS schema_migrations (
      version text PRIMARY KEY, checksum text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())`, `CREATE TABLE IF NOT EXISTS schema_migrations (
      version TEXT NOT NULL PRIMARY KEY, checksum TEXT NOT NULL,
      applied_at TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%f000Z','now'))) STRICT`)); err != nil {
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
		// No arguments, so a file may hold many statements (and $$ bodies).
		if _, err = tx.Exec(ctx, sql); err != nil {
			return fmt.Errorf("migration %s: %w", name, err)
		}
		if _, err = tx.Exec(ctx, "INSERT INTO schema_migrations(version, checksum) VALUES($1,$2)", name, sum); err != nil {
			return err
		}
		applog.Info("db.migration_applied", applog.Fields{"version": name})
	}
	environment, _ := json.Marshal(plaidEnv)
	saved := string(environment)
	if err := tx.QueryRow(ctx, "SELECT CAST(value AS text) FROM settings WHERE key='environment'").Scan(&saved); err != nil && !errors.Is(err, db.ErrNoRows) {
		return err
	}
	if saved != string(environment) {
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
	_, err = tx.Exec(ctx, "INSERT INTO settings(key,value) VALUES('environment', $1) ON CONFLICT DO NOTHING", string(environment))
	return err
}
