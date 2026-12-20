package backup_test

import (
	"context"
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
