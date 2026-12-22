package backup_test

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/server-go/internal/backup"
	"github.com/betty1116/moneyrill/server-go/internal/migrate"
	"github.com/betty1116/moneyrill/server-go/internal/seed"
	"github.com/betty1116/moneyrill/server-go/internal/tokencrypto"
)

// With TEST_DATABASE_URL (a disposable PostgreSQL, database "postgres") and PG_BIN: a seeded installation with a bank
// connection is backed up, then moved into an empty one; the refusals leave the empty one untouched.
func TestImportMovesAnInstallation(t *testing.T) {
	base, bin := os.Getenv("TEST_DATABASE_URL"), os.Getenv("PG_BIN")
	if base == "" || bin == "" {
		t.Skip("TEST_DATABASE_URL and PG_BIN not set")
	}
	ctx := context.Background()
	dbURL := func(name string) string { return strings.Replace(base, "/postgres?", "/"+name+"?", 1) }
	admin, err := pgx.Connect(ctx, base)
	if err != nil {
		t.Fatal(err)
	}
	defer admin.Close(ctx)
	for _, db := range []string{"import_src", "import_dst", "import_dst_import"} {
		admin.Exec(ctx, "DROP DATABASE IF EXISTS "+db)
	}
	admin.Exec(ctx, "CREATE DATABASE import_src")
	admin.Exec(ctx, "CREATE DATABASE import_dst")
	defer func() {
		for _, db := range []string{"import_src", "import_dst", "import_dst_import"} {
			admin.Exec(ctx, "DROP DATABASE IF EXISTS "+db)
		}
	}()

	// The source installation: migrated, seeded, one bank connection under its token key.
	pool := func(u string) *pgxpool.Pool {
		c, _ := pgxpool.ParseConfig(u)
		c.ConnConfig.DefaultQueryExecMode = pgx.QueryExecModeSimpleProtocol
		p, err := pgxpool.NewWithConfig(ctx, c)
		if err != nil {
			t.Fatal(err)
		}
		return p
	}
	src := pool(dbURL("import_src"))
	if err := migrate.Run(ctx, src, moneyrill.Migrations, "server/db/migrations", "sandbox", false); err != nil {
		t.Fatal(err)
	}
	if err := seed.Run(ctx, src, time.Now()); err != nil {
		t.Fatal(err)
	}
	tokenKeyHex := strings.Repeat("5a", 32)
	tokenKey, _ := tokencrypto.ParseKey(tokenKeyHex, "test")
	enc, _ := tokencrypto.Encrypt(tokenKey, "access-sandbox-made-up")
	if _, err := src.Exec(ctx, `INSERT INTO connections(id,institution,token,products,environment) VALUES('item-test','Test Bank',$1,'["transactions"]','sandbox')`, enc); err != nil {
		t.Fatal(err)
	}
	var want int64
	src.QueryRow(ctx, "SELECT count(*) FROM transactions").Scan(&want)
	src.Close()

	backupKey := strings.Repeat("c3", 32)
	m := backup.New(backup.Config{Dir: t.TempDir(), Env: "staging", Key: backupKey, DatabaseURL: dbURL("import_src"), PGBin: bin})
	info, err := m.Run(ctx)
	if err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(m.Cfg.Dir, info.Name)
	opts := backup.ImportOptions{File: file, BackupKey: backupKey, TokenKey: tokenKeyHex, DatabaseURL: dbURL("import_dst"), PGBin: bin, PlaidEnv: "sandbox"}

	empty := func() bool {
		c, err := pgx.Connect(ctx, dbURL("import_dst"))
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close(ctx)
		var exists bool
		c.QueryRow(ctx, "SELECT to_regclass('public.accounts') IS NOT NULL").Scan(&exists)
		return !exists
	}
	refused := func(name string, o backup.ImportOptions, says string) {
		if _, err := backup.Import(ctx, o); err == nil || !strings.Contains(err.Error(), says) {
			t.Fatalf("%s: want an error about %q, got %v", name, says, err)
		}
		if !empty() {
			t.Fatalf("%s: the empty installation was changed", name)
		}
	}
	wrongToken := opts
	wrongToken.TokenKey = strings.Repeat("00", 32)
	refused("wrong token key", wrongToken, "opens 0 of the 1")
	noToken := opts
	noToken.TokenKey = ""
	refused("no token key and no copy in the backup", noToken, "enter the bank key")
	otherEnv := opts
	otherEnv.PlaidEnv = "production"
	refused("other environment", otherEnv, "never mix")
	wrongBackupKey := opts
	wrongBackupKey.BackupKey = strings.Repeat("11", 32)
	refused("wrong backup key", wrongBackupKey, "wrong key")

	sum, err := backup.Import(ctx, opts)
	if err != nil {
		t.Fatal(err)
	}
	if sum.Counts["transactions"] != want || sum.Connections != 1 || sum.TokensOpened != 1 || sum.Environment != "sandbox" {
		t.Fatalf("summary: %+v (want %d transactions)", sum, want)
	}
	dst := pool(dbURL("import_dst"))
	defer dst.Close()
	var got int64
	dst.QueryRow(ctx, "SELECT count(*) FROM transactions").Scan(&got)
	if got != want {
		t.Fatalf("imported %d transactions, want %d", got, want)
	}
	// The server starts on it (same environment), and a second import is refused: it never merges.
	if err := migrate.Run(ctx, dst, moneyrill.Migrations, "server/db/migrations", "sandbox", false); err != nil {
		t.Fatalf("the server would not start on the imported database: %v", err)
	}
	if _, err := backup.Import(ctx, opts); err == nil || !strings.Contains(err.Error(), "already has data") {
		t.Fatalf("a second import must be refused, got %v", err)
	}
}

// The keys are deleted from the Keychain: the recovery key brings them back from the database and from a backup.
func TestTheRecoveryKeyBringsTheKeysBack(t *testing.T) {
	base, bin := os.Getenv("TEST_DATABASE_URL"), os.Getenv("PG_BIN")
	if base == "" || bin == "" {
		t.Skip("TEST_DATABASE_URL and PG_BIN not set")
	}
	ctx := context.Background()
	dbURL := func(name string) string { return strings.Replace(base, "/postgres?", "/"+name+"?", 1) }
	admin, err := pgx.Connect(ctx, base)
	if err != nil {
		t.Fatal(err)
	}
	defer admin.Close(ctx)
	drop := func() {
		for _, db := range []string{"keys_src", "keys_dst", "keys_dst_import"} {
			admin.Exec(ctx, "DROP DATABASE IF EXISTS "+db)
		}
	}
	drop()
	defer drop()
	admin.Exec(ctx, "CREATE DATABASE keys_src")
	admin.Exec(ctx, "CREATE DATABASE keys_dst")
	src := dbURL("keys_src")

	// Never migrated: nothing to lose.
	if s, err := backup.Status(ctx, src); err != nil || s != (backup.KeyStatus{}) {
		t.Fatalf("empty: %+v %v", s, err)
	}
	c, _ := pgxpool.ParseConfig(src)
	c.ConnConfig.DefaultQueryExecMode = pgx.QueryExecModeSimpleProtocol
	pool, err := pgxpool.NewWithConfig(ctx, c)
	if err != nil {
		t.Fatal(err)
	}
	if err := migrate.Run(ctx, pool, moneyrill.Migrations, "server/db/migrations", "sandbox", false); err != nil {
		t.Fatal(err)
	}
	bankKey, recovery, other := strings.Repeat("5a", 32), strings.Repeat("c3", 32), strings.Repeat("11", 32)
	key, _ := tokencrypto.ParseKey(bankKey, "test")
	enc, _ := tokencrypto.Encrypt(key, "access-sandbox-made-up")
	if _, err := pool.Exec(ctx, `INSERT INTO connections(id,institution,token,products,environment) VALUES('item-test','Test Bank',$1,'["transactions"]','sandbox')`, enc); err != nil {
		t.Fatal(err)
	}

	// Without a copy only the bank key itself works.
	if s, err := backup.Status(ctx, src); err != nil || s != (backup.KeyStatus{Connections: 1}) {
		t.Fatalf("no copy: %+v %v", s, err)
	}
	if _, err := backup.Recover(ctx, src, recovery); !errors.Is(err, backup.ErrNoMatch) {
		t.Fatalf("no copy, recovery key: %v", err)
	}
	if r, err := backup.Recover(ctx, src, " "+bankKey+"\n"); err != nil || r.TokenKey != bankKey || r.WasRecoveryKey {
		t.Fatalf("bank key: %+v %v", r, err)
	}

	// A backup makes the copy, and the recovery key opens it.
	want := backup.Keys{TokenKey: bankKey, PlaidClientID: "made-up-id", PlaidSecret: "made-up-secret"}
	m := backup.New(backup.Config{Dir: t.TempDir(), Env: "staging", Key: recovery, DatabaseURL: src, PGBin: bin, Keys: &want})
	info, err := m.Run(ctx)
	if err != nil {
		t.Fatal(err)
	}
	recovers := func(when string) {
		t.Helper()
		if r, err := backup.Recover(ctx, src, recovery); err != nil || r.Keys != want || !r.WasRecoveryKey {
			t.Fatalf("%s: %+v %v", when, r, err)
		}
	}
	recovers("copy")
	if s, _ := backup.Status(ctx, src); !s.HasCopy {
		t.Fatal("the copy must be reported")
	}
	var saved string
	pool.QueryRow(ctx, "SELECT value::text FROM settings WHERE key='key_copy'").Scan(&saved)
	if saved == "" || strings.Contains(saved, bankKey) || strings.Contains(saved, "made-up") {
		t.Fatal("the copy must be encrypted")
	}
	if _, err := backup.Recover(ctx, src, other); !errors.Is(err, backup.ErrNoMatch) {
		t.Fatalf("wrong key: %v", err)
	}
	if _, err := backup.Recover(ctx, src, "abc"); err == nil || !strings.Contains(err.Error(), "64") {
		t.Fatalf("short key: %v", err)
	}
	// A new key that opens nothing must not replace the copy, and missing Plaid keys must not empty it.
	if err := backup.SaveKeyCopyTo(ctx, src, other, backup.Keys{TokenKey: other}); err == nil {
		t.Fatal("a useless key must not replace the copy")
	}
	recovers("after a useless key")
	if err := backup.SaveKeyCopyTo(ctx, src, recovery, backup.Keys{TokenKey: bankKey}); err != nil {
		t.Fatal(err)
	}
	recovers("without Plaid keys")
	pool.Close()

	// On another Mac: the backup and the recovery key are enough.
	sum, err := backup.Import(ctx, backup.ImportOptions{File: filepath.Join(m.Cfg.Dir, info.Name), BackupKey: recovery, DatabaseURL: dbURL("keys_dst"), PGBin: bin, PlaidEnv: "sandbox"})
	if err != nil || sum.Keys == nil || *sum.Keys != want || sum.TokensOpened != 1 {
		t.Fatalf("import: %+v %v", sum, err)
	}
}
