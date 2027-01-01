//go:build !js

package db

import (
	"database/sql"
	"database/sql/driver"
	"errors"
	"net/url"
	"os"
	"strings"
	"time"

	"modernc.org/sqlite"
)

// What sqlite.go needs of the SQLite library. sqlite_js.go has the same for the demo on Cloudflare, where this one does
// not compile.

func init() {
	// now() as in PostgreSQL, so the SQL is the same for both. (The schema's defaults use SQLite's own functions, so
	// that other SQLite tools can still write to the file.)
	sqlite.MustRegisterScalarFunction("now", 0, func(*sqlite.FunctionContext, []driver.Value) (driver.Value, error) {
		return time.Now().UTC().Format(sqliteTime), nil
	})
	// SQLite's own lower() knows only A to Z.
	sqlite.MustRegisterDeterministicScalarFunction("fold", 1, func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
		if s, ok := args[0].(string); ok {
			return strings.ToLower(s), nil
		}
		return args[0], nil
	})
}

// createFile makes the file here so that only the owner can read it; SQLite gives its -wal and -shm files the same
// permissions.
func createFile(path string) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return err
	}
	return f.Close()
}

func openDriver(escapedPath string, q url.Values) (*sql.DB, error) {
	return sql.Open("sqlite", "file:"+escapedPath+"?"+q.Encode())
}

func liteCode(err error) int {
	var e *sqlite.Error
	if errors.As(err, &e) {
		return e.Code()
	}
	return 0
}
