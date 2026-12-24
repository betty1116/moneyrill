package backup_test

import (
	"bytes"
	"context"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/backup"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/enginetest"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
	"github.com/betty1116/moneyrill/src/server/internal/seed"
	"github.com/betty1116/moneyrill/src/server/internal/tokencrypto"
)

var (
	liteBankKey  = strings.Repeat("5a", 32)
	liteRecovery = strings.Repeat("c3", 32)
	liteKeys     = backup.Keys{TokenKey: liteBankKey, PlaidClientID: "made-up-id", PlaidSecret: "made-up-secret"}
)

func open(t *testing.T, path string) *db.DB {
	t.Helper()
	d, err := db.Open(context.Background(), "sqlite:"+path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(d.Close)
	return d
}

// installation is a seeded SQLite installation with one bank connection, and its backups.
func installation(t *testing.T) (*db.DB, *backup.Manager) {
	t.Helper()
	ctx := context.Background()
	path := filepath.Join(t.TempDir(), "with space", "moneyrill.db")
	if err := os.Mkdir(filepath.Dir(path), 0o700); err != nil {
		t.Fatal(err)
	}
	d := open(t, path)
	if err := migrate.Run(ctx, d, "sandbox", false); err != nil {
		t.Fatal(err)
	}
	if err := seed.Run(ctx, d, time.Now()); err != nil {
		t.Fatal(err)
	}
	key, _ := tokencrypto.ParseKey(liteBankKey, "test")
	enc, _ := tokencrypto.Encrypt(key, "access-sandbox-made-up")
	if _, err := d.Exec(ctx, `INSERT INTO connections(id,institution,token,products,environment) VALUES('item-test','Test Bank',$1,'["transactions"]','sandbox')`, enc); err != nil {
		t.Fatal(err)
	}
	return d, backup.New(backup.Config{Dir: t.TempDir(), Env: "staging", Key: liteRecovery, DatabaseURL: "sqlite:" + path, DB: d, Keep: 2, Keys: &liteKeys})
}

func names(t *testing.T, dir string) []string {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	var out []string
	for _, e := range entries {
		out = append(out, e.Name())
	}
	return out
}

// No PostgreSQL tools anywhere: a backup of the running installation, and the recovery key, bring back every row.
func TestSQLiteBackupBringsEverythingBack(t *testing.T) {
	t.Parallel()
	ctx := context.Background()
	src, m := installation(t)
	info, err := m.Run(ctx) // src is open, as in the running server
	if err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(m.Cfg.Dir, info.Name)
	if !strings.HasSuffix(info.Name, ".db.enc") || len(names(t, m.Cfg.Dir)) != 1 {
		t.Fatalf("one .db.enc and nothing else: %v", names(t, m.Cfg.Dir))
	}
	if fi, _ := os.Stat(file); fi.Mode().Perm() != 0o600 {
		t.Fatalf("only the owner may read it: %v", fi.Mode())
	}
	raw, _ := os.ReadFile(file)
	if bytes.Contains(raw, []byte("SQLite format")) || bytes.Contains(raw, []byte("Test Bank")) {
		t.Fatal("the backup must be encrypted")
	}
	path, _ := db.SQLitePath(m.Cfg.DatabaseURL)
	for _, n := range names(t, filepath.Dir(path)) {
		if strings.Contains(n, "tmp") {
			t.Fatalf("a plain copy was left behind: %s", n)
		}
	}
	if sum, err := backup.CheckFile(ctx, file, liteRecovery); err != nil || sum.Connections != 1 || sum.Counts["accounts"] == 0 || sum.Keys != nil {
		t.Fatalf("check: %+v %v", sum, err)
	}

	to := filepath.Join(t.TempDir(), "new.db")
	fresh := open(t, to) // the app has started once: migrated, empty
	if err := migrate.Run(ctx, fresh, "sandbox", false); err != nil {
		t.Fatal(err)
	}
	fresh.Close()
	opts := backup.ImportOptions{File: file, BackupKey: liteRecovery, DatabaseURL: "sqlite:" + to, PlaidEnv: "sandbox"}
	sum, err := backup.Import(ctx, opts)
	if err != nil || sum.Keys == nil || *sum.Keys != liteKeys || sum.TokensOpened != 1 {
		t.Fatalf("import: %+v %v", sum, err)
	}
	if got := names(t, filepath.Dir(to)); !reflect.DeepEqual(got, []string{"new.db"}) {
		t.Fatalf("scratch files were left: %v", got)
	}
	if fi, _ := os.Stat(to); fi.Mode().Perm() != 0o600 {
		t.Fatalf("mode %v", fi.Mode())
	}
	dst := open(t, to)
	if err := migrate.Run(ctx, dst, "sandbox", false); err != nil {
		t.Fatalf("the server would not start on it: %v", err)
	}
	want, got := enginetest.Tables(t, src), enginetest.Tables(t, dst)
	if !reflect.DeepEqual(want, got) {
		t.Fatal("the imported rows differ")
	}
	if _, err := backup.Import(ctx, opts); err == nil || !strings.Contains(err.Error(), "already has data") {
		t.Fatalf("a second import must be refused: %v", err)
	}
	if !reflect.DeepEqual(want, enginetest.Tables(t, dst)) {
		t.Fatal("a refused import changed the data")
	}
}

func TestSQLiteImportRefusals(t *testing.T) {
	t.Parallel()
	ctx := context.Background()
	src, m := installation(t)
	m.Cfg.Keys = nil // no copy of the keys in this one
	info, err := m.Run(ctx)
	if err != nil {
		t.Fatal(err)
	}
	good := filepath.Join(m.Cfg.Dir, info.Name)
	if _, err := src.Exec(ctx, "INSERT INTO schema_migrations(version,checksum) VALUES('999_later.sql','x')"); err != nil {
		t.Fatal(err)
	}
	time.Sleep(1100 * time.Millisecond) // file names carry the second
	if info, err = m.Run(ctx); err != nil {
		t.Fatal(err)
	}
	newer := filepath.Join(m.Cfg.Dir, info.Name)

	raw, _ := os.ReadFile(good)
	dir := t.TempDir()
	write := func(name string, b []byte) string {
		p := filepath.Join(dir, name)
		if err := os.WriteFile(p, b, 0o600); err != nil {
			t.Fatal(err)
		}
		return p
	}
	encrypted := func(name, plain string) string {
		var b bytes.Buffer
		w, _ := backup.NewEncryptWriter(&b, liteRecovery)
		w.Write([]byte(plain))
		w.Close()
		return write(name, b.Bytes())
	}
	// Whole blocks wiped in the middle: it still decrypts, so only reading the database finds it.
	damaged := bytes.Clone(raw)
	for i := len(raw) / 32 * 16; i < len(raw)/32*16+16384; i++ {
		damaged[i] = 0
	}
	to := filepath.Join(t.TempDir(), "new.db")
	base := backup.ImportOptions{File: good, BackupKey: liteRecovery, TokenKey: liteBankKey, DatabaseURL: "sqlite:" + to, PlaidEnv: "sandbox"}
	with := func(f func(*backup.ImportOptions)) backup.ImportOptions { o := base; f(&o); return o }
	file := func(p string) backup.ImportOptions {
		return with(func(o *backup.ImportOptions) { o.File = p })
	}
	for name, c := range map[string]struct {
		o    backup.ImportOptions
		says string
	}{
		"wrong backup key":  {with(func(o *backup.ImportOptions) { o.BackupKey = strings.Repeat("11", 32) }), "wrong key"},
		"wrong token key":   {with(func(o *backup.ImportOptions) { o.TokenKey = strings.Repeat("00", 32) }), "opens 0 of the 1"},
		"no token key":      {with(func(o *backup.ImportOptions) { o.TokenKey = "" }), "enter the bank key"},
		"other environment": {with(func(o *backup.ImportOptions) { o.PlaidEnv = "production" }), "never mix"},
		"newer version":     {file(newer), "newer Moneyrill"},
		"damaged":           {file(write("damaged", damaged)), "damaged"},
		"cut off":           {file(write("cut", raw[:len(raw)/32*16])), ""},
		"PostgreSQL backup": {file(encrypted("pg", "PGDMP"+strings.Repeat("x", 100))), "PostgreSQL installation"},
		"not a database":    {file(encrypted("text", "hello")), "wrong key"},
	} {
		if _, err := backup.Import(ctx, c.o); err == nil || !strings.Contains(err.Error(), c.says) {
			t.Errorf("%s: want an error about %q, got %v", name, c.says, err)
		}
		if got := names(t, filepath.Dir(to)); len(got) > 1 {
			t.Errorf("%s: files were left: %v", name, got)
		}
	}
	d := open(t, to)
	if exists, err := db.TableExists(ctx, d, "accounts"); err != nil || exists {
		t.Fatalf("a refused import changed the empty installation: %v %v", exists, err)
	}
	// d is open and in use, as a running server's is: the import must not swap the file under it.
	if err := migrate.Run(ctx, d, "sandbox", false); err != nil {
		t.Fatal(err)
	}
	if _, err := backup.Import(ctx, base); err == nil || !strings.Contains(err.Error(), "still running") {
		t.Fatalf("a running server: %v", err)
	}
	if err := d.Check(ctx); err != nil {
		t.Fatal(err)
	}
	d.Close()
	if _, err := backup.Import(ctx, base); err != nil {
		t.Fatalf("the good backup must still import: %v", err)
	}
}

// Someone edits while the backup is made: both work, and the backup is one moment, never half of an edit.
func TestSQLiteBackupWhileWriting(t *testing.T) {
	t.Parallel()
	ctx := context.Background()
	d, m := installation(t)
	if _, err := d.Exec(ctx, "INSERT INTO settings(key,value) VALUES('probe_a','0'),('probe_b','0')"); err != nil {
		t.Fatal(err)
	}
	stop, done := make(chan struct{}), make(chan error, 1)
	go func() {
		for i := 1; ; i++ {
			select {
			case <-stop:
				done <- nil
				return
			default:
			}
			if err := d.Tx(ctx, func(tx *db.Tx) error {
				for _, k := range []string{"probe_a", "probe_b"} {
					if _, err := tx.Exec(ctx, "UPDATE settings SET value=$1 WHERE key=$2", fmt.Sprint(i), k); err != nil {
						return err
					}
				}
				return nil
			}); err != nil {
				done <- err
				return
			}
		}
	}()
	info, err := m.Run(ctx)
	close(stop)
	if werr := <-done; werr != nil || err != nil {
		t.Fatalf("writer %v, backup %v", werr, err)
	}
	if s, err := backup.Status(ctx, m.Cfg.DatabaseURL); err != nil || !s.HasCopy {
		t.Fatalf("the copy of the keys was not saved beside a busy writer: %+v %v", s, err)
	}
	to := filepath.Join(t.TempDir(), "new.db")
	if _, err := backup.Import(ctx, backup.ImportOptions{File: filepath.Join(m.Cfg.Dir, info.Name), BackupKey: liteRecovery, DatabaseURL: "sqlite:" + to, PlaidEnv: "sandbox"}); err != nil {
		t.Fatal(err)
	}
	var a, b string
	if err := open(t, to).QueryRow(ctx, "SELECT (SELECT value FROM settings WHERE key='probe_a'),(SELECT value FROM settings WHERE key='probe_b')").Scan(&a, &b); err != nil || a != b {
		t.Fatalf("half an edit: %s %s %v", a, b, err)
	}
}

func TestSQLiteRotationAndFailures(t *testing.T) {
	t.Parallel()
	ctx := context.Background()
	d, m := installation(t)
	// Kept from before the move to SQLite, and from another environment: never counted, never removed.
	for _, n := range []string{"staging-20200101-000000.dump.enc", "production-20200101-000000.db.enc"} {
		os.WriteFile(filepath.Join(m.Cfg.Dir, n), []byte("x"), 0o600)
	}
	if !m.Due(time.Now(), 24*time.Hour) {
		t.Fatal("an old PostgreSQL backup is not a backup of this database")
	}
	// What a backup cut off by a power cut leaves.
	path, _ := db.SQLitePath(m.Cfg.DatabaseURL)
	os.WriteFile(path+".backup-tmp", []byte("half"), 0o600)
	os.WriteFile(filepath.Join(m.Cfg.Dir, ".staging-20200101-000000.db.enc.tmp"), []byte("half"), 0o600)
	for i := 0; i < 3; i++ {
		if _, err := m.Run(ctx); err != nil {
			t.Fatal(err)
		}
		time.Sleep(1100 * time.Millisecond)
	}
	if got := names(t, m.Cfg.Dir); len(got) != 4 || len(m.List()) != 2 {
		t.Fatalf("2 kept and 2 left alone: %v", got)
	}
	if _, err := os.Stat(path + ".backup-tmp"); err == nil {
		t.Fatal("the plain copy of the cut-off backup is still there")
	}
	// A copy that is not a usable Moneyrill database is reported, and the good backups stay.
	before := m.List()
	d.Close()
	m.Cfg.DB = nil // and without a running server
	broken := open(t, path)
	if err := broken.Tx(ctx, func(tx *db.Tx) error {
		_, err := tx.Exec(ctx, "DELETE FROM settings WHERE key='environment'")
		return err
	}); err != nil {
		t.Fatal(err)
	}
	if _, err := m.Run(ctx); err == nil || m.LastError() == "" || !reflect.DeepEqual(before, m.List()) {
		t.Fatalf("a backup that is not usable must be reported and removed: %v", err)
	}
	// No database: an error, and none is made.
	none := filepath.Join(t.TempDir(), "none.db")
	missing := backup.New(backup.Config{Dir: t.TempDir(), Env: "staging", Key: liteRecovery, DatabaseURL: "sqlite:" + none})
	if _, err := missing.Run(ctx); err == nil || len(missing.List()) != 0 {
		t.Fatalf("missing database: %v", err)
	}
	if _, err := os.Stat(none); err == nil {
		t.Fatal("a backup must not create the database")
	}
}

// An update never changes the database without a backup of how it was; a new or an up-to-date one needs none.
func TestABackupComesBeforeMigrations(t *testing.T) {
	ctx := context.Background()
	d, m := installation(t)
	if err := m.BeforeMigrations(ctx, d); err != nil || len(names(t, m.Cfg.Dir)) != 0 {
		t.Fatalf("up to date: %v %v", err, names(t, m.Cfg.Dir))
	}
	empty := open(t, filepath.Join(t.TempDir(), "new.db"))
	if err := m.BeforeMigrations(ctx, empty); err != nil || len(names(t, m.Cfg.Dir)) != 0 {
		t.Fatalf("a new database: %v %v", err, names(t, m.Cfg.Dir))
	}
	// As a version without the last migration left it.
	if _, err := d.Exec(ctx, "UPDATE schema_migrations SET version='000_earlier.sql' WHERE version=(SELECT max(version) FROM schema_migrations)"); err != nil {
		t.Fatal(err)
	}
	if err := m.BeforeMigrations(ctx, d); err != nil {
		t.Fatal(err)
	}
	made := names(t, m.Cfg.Dir)
	if len(made) != 1 {
		t.Fatalf("one backup, got %v", made)
	}
	if sum, err := backup.CheckFile(ctx, filepath.Join(m.Cfg.Dir, made[0]), liteRecovery); err != nil || sum.Connections != 1 {
		t.Fatalf("the backup holds the data: %+v %v", sum, err)
	}
	blocked := filepath.Join(t.TempDir(), "file")
	if err := os.WriteFile(blocked, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	m.Cfg.Dir = blocked
	if err := m.BeforeMigrations(ctx, d); err == nil {
		t.Fatal("without a backup the update must not go on")
	}
}
