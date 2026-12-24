package backup_test

import (
	"context"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/betty1116/moneyrill/src/server/internal/backup"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
	"github.com/betty1116/moneyrill/src/server/internal/db/enginetest"
	"github.com/betty1116/moneyrill/src/server/internal/tokencrypto"
)

// A converted installation goes on: its backup is a SQLite one, and the keys fit.
func TestExportChecksWhoseDataItIs(t *testing.T) {
	ctx := context.Background()
	src := dbtest.Postgres(t)
	enginetest.Fill(t, src)
	var name string
	if err := src.QueryRow(ctx, "SELECT current_database()").Scan(&name); err != nil {
		t.Fatal(err)
	}
	u, err := url.Parse(os.Getenv("TEST_DATABASE_URL"))
	if err != nil {
		t.Fatal(err)
	}
	u.Path = "/" + name
	address := u.String()
	key, _ := tokencrypto.ParseKey(liteBankKey, "test")
	enc, _ := tokencrypto.Encrypt(key, "access-sandbox-made-up")
	if _, err := src.Exec(ctx, "UPDATE connections SET token=$1", enc); err != nil {
		t.Fatal(err)
	}
	if _, err := src.Exec(ctx, `INSERT INTO connections(id,institution,token,products,environment) VALUES('item-test','Test Bank',$1,'["transactions"]','sandbox')`, enc); err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	o := backup.ExportOptions{DatabaseURL: address, To: filepath.Join(dir, "new.db"), PlaidEnv: "sandbox", TokenKey: liteBankKey}
	for says, change := range map[string]func(*backup.ExportOptions){
		"never mix":      func(o *backup.ExportOptions) { o.PlaidEnv = "production" },
		"opens 0 of":     func(o *backup.ExportOptions) { o.TokenKey = strings.Repeat("00", 32) },
		"64":             func(o *backup.ExportOptions) { o.TokenKey = "" },
		"not PostgreSQL": func(o *backup.ExportOptions) { o.DatabaseURL = "sqlite:" + filepath.Join(t.TempDir(), "x.db") },
	} {
		bad := o
		change(&bad)
		if _, err := backup.Export(ctx, bad); err == nil || !strings.Contains(err.Error(), says) {
			t.Errorf("want an error about %q, got %v", says, err)
		}
		if got := names(t, dir); len(got) != 0 {
			t.Errorf("%s: files were left: %v", says, got)
		}
	}
	same := o
	same.TokenKey, same.SameKeys, same.To = "", true, filepath.Join(t.TempDir(), "same.db")
	if sum, err := backup.Export(ctx, same); err != nil || sum.TokensOpened != 0 || sum.Connections == 0 {
		t.Fatalf("the same installation: %+v %v", sum, err)
	}
	same.PlaidEnv, same.To = "production", same.To+"2"
	if _, err := backup.Export(ctx, same); err == nil {
		t.Fatal("the same installation must be of the same kind")
	}
	sum, err := backup.Export(ctx, o)
	if err != nil || sum.TokensOpened == 0 || sum.TokensOpened != sum.Connections || sum.Rows["settings"] == 0 {
		t.Fatalf("%+v %v", sum, err)
	}
	m := backup.New(backup.Config{Dir: t.TempDir(), Env: "staging", Key: liteRecovery, DatabaseURL: "sqlite:" + o.To, Keys: &liteKeys})
	info, err := m.Run(ctx)
	if err != nil {
		t.Fatal(err)
	}
	to := filepath.Join(t.TempDir(), "mac.db")
	if _, err := backup.Import(ctx, backup.ImportOptions{File: filepath.Join(m.Cfg.Dir, info.Name), BackupKey: liteRecovery, DatabaseURL: "sqlite:" + to, PlaidEnv: "sandbox"}); err != nil {
		t.Fatal(err)
	}
	if _, err := backup.Status(ctx, "sqlite:"+to); err != nil {
		t.Fatal(err)
	}
}
