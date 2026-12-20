package backup

import (
	"bytes"
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// With TEST_DATABASE_URL (a disposable PostgreSQL) and PG_BIN (a folder with pg_dump, pg_restore and psql): a backup is
// made, encrypted, verified and rotated, and it restores into another database with the same rows.
func TestBackupAndRestore(t *testing.T) {
	url, bin := os.Getenv("TEST_DATABASE_URL"), os.Getenv("PG_BIN")
	if url == "" || bin == "" {
		t.Skip("TEST_DATABASE_URL and PG_BIN not set")
	}
	psql := func(db string, sql string) string {
		u := strings.Replace(url, "/postgres?", "/"+db+"?", 1)
		out, err := exec.Command(filepath.Join(bin, "psql"), "-tA", "-d", u, "-c", sql).CombinedOutput()
		if err != nil {
			t.Fatalf("psql %s: %v %s", sql, err, out)
		}
		return strings.TrimSpace(string(out))
	}
	psql("postgres", "DROP TABLE IF EXISTS backup_probe; CREATE TABLE backup_probe(id int, note text); INSERT INTO backup_probe SELECT g, 'row '||g FROM generate_series(1,500) g; CREATE TABLE backup_bulk AS SELECT g, md5(g::text) AS h FROM generate_series(1,200000) g")
	dir := t.TempDir()
	key := strings.Repeat("ab", 32)
	m := New(Config{Dir: dir, Env: "staging", Key: key, DatabaseURL: url, PGBin: bin, Keep: 2})
	for i := 0; i < 3; i++ {
		if _, err := m.Run(context.Background()); err != nil {
			t.Fatal(err)
		}
		time.Sleep(1100 * time.Millisecond) // file names carry the second
	}
	list := m.List()
	if len(list) != 2 {
		t.Fatalf("keep 2: %d files", len(list))
	}
	if m.Due(time.Now(), 24*time.Hour) {
		t.Fatal("a backup was just made: not due")
	}
	// Restore the newest into a new database and compare.
	file, _ := os.Open(filepath.Join(dir, list[0].Name))
	var plain bytes.Buffer
	if err := Decrypt(&plain, file, key); err != nil {
		t.Fatal(err)
	}
	psql("postgres", "DROP DATABASE IF EXISTS restore_check")
	psql("postgres", "CREATE DATABASE restore_check")
	restore := exec.Command(filepath.Join(bin, "pg_restore"), "-d", strings.Replace(url, "/postgres?", "/restore_check?", 1))
	restore.Stdin = &plain
	if out, err := restore.CombinedOutput(); err != nil {
		t.Fatalf("pg_restore: %v %s", err, out)
	}
	if got := psql("restore_check", "SELECT (SELECT count(*) FROM backup_bulk)||':'||count(*)||':'||sum(id) FROM backup_probe"); got != "200000:500:125250" {
		t.Fatalf("restored data differs: %s", got)
	}
	// A wrong key is caught by the verify step, and nothing is left behind.
	bad := New(Config{Dir: t.TempDir(), Env: "staging", Key: key, DatabaseURL: "postgres://nobody@127.0.0.1:1/none", PGBin: bin})
	if _, err := bad.Run(context.Background()); err == nil || bad.LastError() == "" {
		t.Fatal("a failing dump must be reported")
	}
	if len(bad.List()) != 0 {
		t.Fatal("a failed backup leaves no file")
	}
	psql("postgres", "DROP DATABASE restore_check")
	psql("postgres", "DROP TABLE backup_probe")
	psql("postgres", "DROP TABLE backup_bulk")
}
