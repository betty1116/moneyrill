package db

import (
	"context"
	"database/sql"
	"errors"
	"net/url"
	"strings"
	"time"

	"github.com/ncruces/go-sqlite3"
	"github.com/ncruces/go-sqlite3/driver"
	"github.com/ncruces/go-sqlite3/ext/serdes"
	"github.com/ncruces/go-sqlite3/vfs/memdb"
)

// The SQLite library of the demo on Cloudflare (src/demo): WebAssembly has no files, so the database is in memory.
// sqlite_native.go is the one of the real app.

// Load puts a database file in memory, for Open("sqlite:/name").
func Load(name string, file []byte) { memdb.Create(name, file) }

// Dump is the database as it is at this moment, as a file for Load.
func (d *DB) Dump(ctx context.Context) (file []byte, err error) {
	c, err := d.e.(liteEngine).reader.Conn(ctx)
	if err != nil {
		return nil, err
	}
	defer c.Close()
	err = c.Raw(func(raw any) error {
		file, err = serdes.Serialize(raw.(driver.Conn).Raw(), "main")
		return err
	})
	return file, err
}

func createFile(string) error { return nil }

func openDriver(escapedPath string, q url.Values) (*sql.DB, error) {
	q.Set("vfs", "memdb")
	return driver.Open("file:"+escapedPath+"?"+q.Encode(), func(c *sqlite3.Conn) error {
		now := func(ctx sqlite3.Context, _ ...sqlite3.Value) {
			ctx.ResultText(time.Now().UTC().Format(sqliteTime))
		}
		fold := func(ctx sqlite3.Context, args ...sqlite3.Value) {
			if args[0].Type() == sqlite3.TEXT {
				ctx.ResultText(strings.ToLower(args[0].Text()))
				return
			}
			ctx.ResultValue(args[0])
		}
		return errors.Join(c.CreateFunction("now", 0, 0, now), c.CreateFunction("fold", 1, sqlite3.DETERMINISTIC, fold))
	})
}

func liteCode(err error) int {
	var e *sqlite3.Error
	if errors.As(err, &e) {
		return int(e.ExtendedCode())
	}
	return 0
}
