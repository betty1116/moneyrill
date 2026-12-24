package backup

import (
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/src/server/internal/convert"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
	"github.com/betty1116/moneyrill/src/server/internal/tokencrypto"
)

// snapshot copies the database at path, checks the copy, and passes it on to out. The plain copy stays next to the
// database, never in the backup folder (which may be synced elsewhere), and is removed again. running is the server's
// open database, or nil.
func snapshot(ctx context.Context, running *db.DB, path string, out io.Writer) error {
	if _, err := os.Stat(path); err != nil { // opening it would make an empty one
		return fmt.Errorf("there is no database to back up: %w", err)
	}
	plain := path + ".backup-tmp"
	db.RemoveFiles(plain) // of a backup that was cut off
	defer db.RemoveFiles(plain)
	err := func() error {
		if running != nil {
			return running.Snapshot(ctx, plain)
		}
		d, err := db.Open(ctx, "sqlite:"+path)
		if err != nil {
			return err
		}
		defer d.Close()
		return d.Snapshot(ctx, plain)
	}()
	if err != nil {
		return fmt.Errorf("the database could not be copied: %w", err)
	}
	f, err := os.Open(plain)
	if err != nil {
		return err
	}
	defer f.Close()
	if _, err := io.Copy(out, f); err != nil {
		return err
	}
	// Checked after it is read: opening it as a database changes the file (it becomes WAL).
	d, err := db.Open(ctx, "sqlite:"+plain)
	if err != nil {
		return err
	}
	defer d.Close()
	if err := d.Check(ctx); err != nil {
		return err
	}
	if environment, err := readSetting(ctx, d, "environment"); err != nil || environment == "" {
		return errors.New("this is not a Moneyrill database")
	}
	return nil
}

// sameContent decrypts the finished backup and compares it with the sum of what went in.
func sameContent(file, key string, want []byte) error {
	f, err := os.Open(file)
	if err != nil {
		return err
	}
	defer f.Close()
	sum := sha256.New()
	if err := decryptAs(sum, f, key, sqliteBackup); err != nil {
		return err
	}
	if !bytes.Equal(sum.Sum(nil), want) {
		return errors.New("it reads back differently")
	}
	return nil
}

// importSQLite is Import for a backup of a SQLite installation, into the SQLite database at path.
func importSQLite(ctx context.Context, o ImportOptions, path string) (sum ImportSummary, err error) {
	if err := mustBeEmpty(ctx, o.DatabaseURL); err != nil {
		return sum, err
	}
	scratch := path + ".import"
	db.RemoveFiles(scratch)
	defer db.RemoveFiles(scratch) // it is gone from here once it is in place
	if err := decryptToFile(scratch, o.File, o.BackupKey); err != nil {
		return sum, err
	}
	err = func() error {
		d, err := db.Open(ctx, "sqlite:"+scratch)
		if err != nil {
			return fmt.Errorf("the backup could not be opened: %w", err)
		}
		defer d.Close()
		if err := inspect(ctx, d, o, &sum); err != nil {
			return err
		}
		return startable(ctx, d, sum.Environment)
	}()
	if err != nil {
		return sum, err
	}
	if err := mustBeEmpty(ctx, o.DatabaseURL); err != nil { // nothing may have arrived meanwhile
		return sum, err
	}
	if err := db.Replace(ctx, path, scratch); err != nil {
		return sum, fmt.Errorf("could not replace the empty database (is the server still running?): %w", err)
	}
	return sum, nil
}

// decryptToFile writes the plain database of a backup to a new file that only the owner can read.
func decryptToFile(to, backup, key string) error {
	in, err := os.Open(backup)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.OpenFile(to, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	err = decryptAs(out, in, key, sqliteBackup)
	if err == nil {
		err = out.Sync()
	}
	return errors.Join(err, out.Close())
}

// startable applies the migrations a backup of an earlier version lacks, as the server would, and refuses a backup of
// a later version.
func startable(ctx context.Context, d *db.DB, environment string) error {
	files, err := moneyrill.Migrations.ReadDir("src/server/migrations-sqlite")
	if err != nil {
		return err
	}
	known := map[string]bool{}
	for _, f := range files {
		known[f.Name()] = true
	}
	rows, err := d.Query(ctx, "SELECT version FROM schema_migrations")
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var version string
		if err := rows.Scan(&version); err != nil {
			return err
		}
		if !known[version] {
			return errors.New("this backup was made by a newer Moneyrill: update this one first")
		}
	}
	if rows.Err() != nil {
		return rows.Err()
	}
	return migrate.Run(ctx, d, environment, environment == "production")
}

// CheckFile proves that a SQLite backup restores: it is decrypted into a private temporary folder, checked and counted.
func CheckFile(ctx context.Context, file, key string) (ImportSummary, error) {
	var sum ImportSummary
	err := Unpacked(ctx, file, key, func(d *db.DB) error {
		if err := count(ctx, d, &sum); err != nil {
			return err
		}
		_, all, err := connectionsOpened(ctx, d, "")
		sum.Connections = int64(all)
		return err
	})
	return sum, err
}

// Unpacked calls fn with the database of a SQLite backup, decrypted into a private temporary folder that is removed again.
func Unpacked(ctx context.Context, file, key string, fn func(*db.DB) error) error {
	dir, err := os.MkdirTemp("", "moneyrill-check-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	plain := filepath.Join(dir, "backup.db")
	if err := decryptToFile(plain, file, key); err != nil {
		return err
	}
	d, err := db.Open(ctx, "sqlite:"+plain)
	if err != nil {
		return err
	}
	defer d.Close()
	return fn(d)
}

// Stream writes an encrypted backup of the SQLite database at path to out. It is for a process beside the server
// (scripts/backup.sh runs it in the app's container): it only reads the database, so it never waits for the server.
// Whoever keeps the output must check it (CheckFile), and drop it when this fails.
func Stream(ctx context.Context, path, key string, out io.Writer) error {
	if _, err := tokencrypto.ParseKey(key, "the backup key"); err != nil {
		return err
	}
	enc, err := NewEncryptWriter(out, key)
	if err != nil {
		return err
	}
	if err := snapshot(ctx, nil, path, enc); err != nil {
		return err
	}
	return enc.Close()
}

// DatabaseStatus is what the release scripts ask of a SQLite database: counts and migrations, never amounts.
type DatabaseStatus struct {
	ImportSummary
	Migrations []string `json:"migrations"`
}

// CheckDatabase says what is in the SQLite database at path, which must exist and be undamaged. It changes nothing.
func CheckDatabase(ctx context.Context, path string) (DatabaseStatus, error) {
	var st DatabaseStatus
	if _, err := os.Stat(path); err != nil { // opening it would make an empty one
		return st, fmt.Errorf("there is no database: %w", err)
	}
	d, err := db.Open(ctx, "sqlite:"+path)
	if err != nil {
		return st, err
	}
	defer d.Close()
	if err := count(ctx, d, &st.ImportSummary); err != nil {
		return st, err
	}
	_, all, err := connectionsOpened(ctx, d, "")
	if err != nil {
		return st, err
	}
	st.Connections = int64(all)
	rows, err := d.Query(ctx, "SELECT version FROM schema_migrations ORDER BY version")
	if err != nil {
		return st, err
	}
	defer rows.Close()
	for rows.Next() {
		var v string
		if err := rows.Scan(&v); err != nil {
			return st, err
		}
		st.Migrations = append(st.Migrations, v)
	}
	return st, rows.Err()
}

// ExportOptions turns the PostgreSQL database of an installation, best a restored backup, into a SQLite file.
type ExportOptions struct {
	DatabaseURL string // PostgreSQL; only read
	To          string // the new file
	PlaidEnv    string // what the database must be: "sandbox" or "production"
	TokenKey    string // must open every bank connection in it
	SameKeys    bool   // the file replaces the database of the same installation, whose key stays where it is (the Keychain): the tokens are counted, not opened
}

// ExportSummary is ImportSummary with the rows of every table.
type ExportSummary struct {
	ImportSummary
	Rows map[string]int64 `json:"rows"`
}

// Export converts the database, compares every value, and checks that this installation could go on with the file.
func Export(ctx context.Context, o ExportOptions) (ExportSummary, error) {
	var sum ExportSummary
	if !o.SameKeys {
		if _, err := tokencrypto.ParseKey(o.TokenKey, "the token key"); err != nil {
			return sum, err
		}
	}
	src, err := db.Open(ctx, o.DatabaseURL)
	if err != nil {
		return sum, err
	}
	defer src.Close()
	sum.Rows, err = convert.ToSQLite(ctx, src, o.To, func(d *db.DB) error {
		if o.SameKeys {
			if err := count(ctx, d, &sum.ImportSummary); err != nil {
				return err
			}
			if sum.Environment != o.PlaidEnv {
				return fmt.Errorf("this database is %s, not %s", sum.Environment, o.PlaidEnv)
			}
			_, all, err := connectionsOpened(ctx, d, "")
			sum.Connections = int64(all)
			return err
		}
		return inspect(ctx, d, ImportOptions{PlaidEnv: o.PlaidEnv, TokenKey: o.TokenKey}, &sum.ImportSummary)
	})
	return sum, err
}
