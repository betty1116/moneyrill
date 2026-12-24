package backup_test

import (
	"bytes"
	"context"
	"io"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/backup"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/enginetest"
)

// What scripts/backup.sh does: a second process copies the database while the server has a write open.
func TestStreamBesideABusyServer(t *testing.T) {
	t.Parallel()
	ctx := context.Background()
	src, m := installation(t)
	path, _ := db.SQLitePath(m.Cfg.DatabaseURL)
	want := enginetest.Tables(t, src)
	var out bytes.Buffer
	err := src.Tx(ctx, func(tx *db.Tx) error {
		if _, err := tx.Exec(ctx, "UPDATE accounts SET name='not committed'"); err != nil {
			return err
		}
		if err := backup.Stream(ctx, path, liteRecovery, &out); err != nil {
			t.Fatalf("a backup must not wait for the server: %v", err)
		}
		return io.EOF // roll back
	})
	if err != io.EOF {
		t.Fatal(err)
	}
	file := filepath.Join(t.TempDir(), "b.db.enc")
	if err := os.WriteFile(file, out.Bytes(), 0o600); err != nil {
		t.Fatal(err)
	}
	err = backup.Unpacked(ctx, file, liteRecovery, func(d *db.DB) error {
		if !reflect.DeepEqual(want, enginetest.Tables(t, d)) {
			t.Fatal("the backup is not what was committed")
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	// Cut short, as when the connection to the container breaks.
	if err := os.WriteFile(file, out.Bytes()[:out.Len()/2/16*16], 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := backup.CheckFile(ctx, file, liteRecovery); err == nil {
		t.Fatal("half a backup must not pass")
	}
	for _, n := range names(t, filepath.Dir(path)) {
		if strings.Contains(n, "tmp") {
			t.Fatalf("a plain copy was left behind: %s", n)
		}
	}
	missing := filepath.Join(t.TempDir(), "none.db")
	if err := backup.Stream(ctx, missing, liteRecovery, io.Discard); err == nil {
		t.Fatal("no database, no backup")
	}
	if _, err := os.Stat(missing); err == nil {
		t.Fatal("asking for a backup made a database")
	}
	if err := backup.Stream(ctx, path, "short", io.Discard); err == nil {
		t.Fatal("a bad key must be refused")
	}
}

func TestCheckDatabaseAndSetAside(t *testing.T) {
	t.Parallel()
	ctx := context.Background()
	src, m := installation(t)
	path, _ := db.SQLitePath(m.Cfg.DatabaseURL)
	want := enginetest.Tables(t, src)
	st, err := backup.CheckDatabase(ctx, path) // the server is running
	if err != nil || st.Environment != "sandbox" || st.Counts["accounts"] == 0 || st.Connections != 1 || len(st.Migrations) == 0 || st.Migrations[0] != "001_schema.sql" {
		t.Fatalf("%+v %v", st, err)
	}
	missing := filepath.Join(t.TempDir(), "none.db")
	if _, err := backup.CheckDatabase(ctx, missing); err == nil {
		t.Fatal("no database must be an error")
	}
	if _, err := os.Stat(missing); err == nil {
		t.Fatal("checking made a database")
	}

	to := filepath.Join(filepath.Dir(path), "aside.db")
	if err := db.SetAside(ctx, path, to); err == nil || !strings.Contains(err.Error(), "in use") {
		t.Fatalf("a database in use must stay: %v", err)
	}
	src.Close()
	if err := os.WriteFile(to, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := db.SetAside(ctx, path, to); err == nil {
		t.Fatal("it must never replace a file")
	}
	_ = os.Remove(to)
	if err := db.SetAside(ctx, path, to); err != nil {
		t.Fatal(err)
	}
	if got := names(t, filepath.Dir(path)); !reflect.DeepEqual(got, []string{"aside.db"}) {
		t.Fatalf("files: %v", got)
	}
	if !reflect.DeepEqual(want, enginetest.Tables(t, open(t, to))) {
		t.Fatal("the rows changed")
	}
}
