// Package dbtest opens the disposable database of the tests that need one.
package dbtest

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
)

// Open is the database at TEST_DATABASE_URL, closed when the test ends. The test is skipped without one.
func Open(t testing.TB) *db.DB {
	t.Helper()
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	return OpenURL(t, url)
}

// Each runs fn on an empty database of each engine: SQLite always, in a file of its own, and PostgreSQL when
// TEST_DATABASE_URL is set, in a database made for this test.
func Each(t *testing.T, fn func(t *testing.T, d *db.DB)) {
	t.Run("sqlite", func(t *testing.T) { fn(t, SQLite(t)) })
	t.Run("postgres", func(t *testing.T) { fn(t, Postgres(t)) })
}

// SQLite is a new SQLite database in the test's own folder.
func SQLite(t testing.TB) *db.DB {
	t.Helper()
	return OpenURL(t, "sqlite:"+filepath.Join(t.TempDir(), "test.db"))
}

// Postgres is a new PostgreSQL database, dropped when the test ends. The test is skipped without TEST_DATABASE_URL.
func Postgres(t testing.TB) *db.DB {
	t.Helper()
	admin := Open(t)
	u, err := url.Parse(os.Getenv("TEST_DATABASE_URL"))
	if err != nil {
		t.Fatal(err)
	}
	name := fmt.Sprintf("scratch_%d", time.Now().UnixNano())
	if _, err := admin.Exec(context.Background(), "CREATE DATABASE "+name); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = admin.Exec(context.Background(), "DROP DATABASE "+name) }) // after the pool on it is closed
	u.Path = "/" + name
	return OpenURL(t, u.String())
}

// OpenURL is Open for a given address.
func OpenURL(t testing.TB, url string) *db.DB {
	t.Helper()
	d, err := db.Open(context.Background(), url)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(d.Close)
	return d
}

// RolledBack runs fn in a transaction that never commits: the tests share one database.
func RolledBack(t testing.TB, d *db.DB, fn func(tx *db.Tx)) {
	t.Helper()
	undo := errors.New("undo")
	if err := d.Tx(context.Background(), func(tx *db.Tx) error { fn(tx); return undo }); err != undo {
		t.Fatal(err)
	}
}
