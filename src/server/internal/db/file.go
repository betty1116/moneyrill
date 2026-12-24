package db

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"strings"
)

// SQLitePath is the file of a "sqlite:/path" address, and false for a PostgreSQL one.
func SQLitePath(url string) (string, bool) { return strings.CutPrefix(url, "sqlite:") }

// Snapshot writes the SQLite database as it is at this moment to a new file at path, which only the owner can read.
// The server goes on reading and writing meanwhile.
func (d *DB) Snapshot(ctx context.Context, path string) error {
	e, ok := d.e.(liteEngine)
	if !ok {
		return errors.New("only a SQLite database can be copied to a file")
	}
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600) // VACUUM INTO fills an empty file
	if err != nil {
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	c, err := e.reader.Conn(ctx)
	if err != nil {
		return err
	}
	defer c.Close()
	// A reader refuses all writes, also to another file; this one reads the database and nothing else.
	if _, err := c.ExecContext(ctx, "PRAGMA query_only=0"); err != nil {
		return err
	}
	defer c.ExecContext(context.WithoutCancel(ctx), "PRAGMA query_only=1") //nolint:errcheck
	_, err = c.ExecContext(ctx, "VACUUM INTO $1", path)
	return err
}

// Check reads the whole SQLite database: a damaged page, or a row that refers to one that does not exist, is an error.
func (d *DB) Check(ctx context.Context) error {
	var result string
	if err := d.QueryRow(ctx, "SELECT integrity_check FROM pragma_integrity_check LIMIT 1").Scan(&result); err != nil {
		return fmt.Errorf("the database is damaged: %w", err)
	}
	if result != "ok" {
		return fmt.Errorf("the database is damaged: %s", result)
	}
	var broken int
	if err := d.QueryRow(ctx, "SELECT count(*) FROM pragma_foreign_key_check").Scan(&broken); err != nil {
		return err
	}
	if broken > 0 {
		return fmt.Errorf("the database is damaged: %d rows refer to a row that does not exist", broken)
	}
	return nil
}

// Replace puts the closed SQLite file at from in the place of the one at path, in one step. It refuses while any
// program has the file at path open: that program would go on writing to the file it knew.
func Replace(ctx context.Context, path, from string) error {
	if _, err := os.Stat(path); err == nil {
		if err := release(ctx, path); err != nil {
			return err
		}
	}
	for _, f := range []string{path + "-wal", path + "-shm", from + "-wal"} {
		if fi, err := os.Stat(f); err == nil && fi.Size() > 0 {
			return fmt.Errorf("the database is in use: %s is still there", filepath.Base(f))
		}
	}
	if err := os.Rename(from, path); err != nil {
		return err
	}
	return SyncDir(filepath.Dir(path))
}

// SetAside renames the SQLite file at path to the new name to, with everything in it. It refuses while any program has
// the file open.
func SetAside(ctx context.Context, path, to string) error {
	if _, err := os.Stat(path); err != nil {
		return err
	}
	if _, err := os.Lstat(to); err == nil {
		return fmt.Errorf("%s is already there", filepath.Base(to))
	}
	if err := release(ctx, path); err != nil {
		return err
	}
	if err := os.Rename(path, to); err != nil {
		return err
	}
	return SyncDir(filepath.Dir(path))
}

// release folds the -wal file into the database at path and takes it away. That needs the file to itself, so it is an
// error while any program has it open.
func release(ctx context.Context, path string) error {
	d, err := sql.Open("sqlite", "file:"+(&url.URL{Path: path}).EscapedPath()+"?_pragma=busy_timeout(1000)")
	if err != nil {
		return err
	}
	d.SetMaxOpenConns(1)
	var mode string
	err = d.QueryRowContext(ctx, "PRAGMA journal_mode=DELETE").Scan(&mode)
	if cerr := d.Close(); err == nil {
		err = cerr
	}
	if err != nil || mode != "delete" {
		return errors.Join(errors.New("the database is in use"), err)
	}
	return nil
}

// SyncDir makes a rename or a new file in dir survive a power cut.
func SyncDir(dir string) error {
	f, err := os.Open(dir)
	if err != nil {
		return err
	}
	defer f.Close()
	return f.Sync()
}

// RemoveFiles deletes a SQLite file and what belongs to it. For scratch copies only.
func RemoveFiles(path string) {
	for _, suffix := range []string{"", "-wal", "-shm", "-journal"} {
		_ = os.Remove(path + suffix)
	}
}
