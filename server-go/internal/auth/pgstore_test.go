package auth

import (
	"context"
	"os"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/server-go/internal/migrate"
	"github.com/betty1116/moneyrill/server-go/internal/passphrase"
)

// Needs a disposable database: TEST_DATABASE_URL=postgres://user:pw@127.0.0.1:PORT/db (see server-go/README.md).
func TestPgStoreAndService(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if err := migrate.Run(ctx, pool, moneyrill.Migrations, "server/db/migrations", "sandbox", false); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, "DELETE FROM settings WHERE key='auth_passphrase'; DELETE FROM sessions"); err != nil {
		t.Fatal(err)
	}
	svc := New(PgStore{Pool: pool}, 0)
	const pass = "a long enough passphrase"
	p := pass
	if _, err := svc.Login(ctx, &p, "c"); err == nil || err.(*Error).Status != 503 {
		t.Fatalf("login before setup: %v", err)
	}
	token, err := svc.Setup(ctx, &p, "c")
	if err != nil {
		t.Fatal(err)
	}
	if st, _ := svc.Status(ctx, Cookie+"="+token); !st.Configured || !st.Authenticated {
		t.Fatalf("status %+v", st)
	}
	// The row is exactly the record the Node server writes: {salt, hash, N, r, p}.
	var rawKeys int
	if err := pool.QueryRow(ctx, `SELECT count(*) FROM jsonb_object_keys((SELECT value FROM settings WHERE key='auth_passphrase'))`).Scan(&rawKeys); err != nil || rawKeys != 5 {
		t.Fatalf("keys %d %v", rawKeys, err)
	}
	if _, err := svc.Setup(ctx, &p, "c"); err == nil || err.(*Error).Status != 409 {
		t.Fatalf("second setup: %v", err)
	}
	// Only the hash of the token is stored; an expired session does not count.
	var stored string
	if err := pool.QueryRow(ctx, "SELECT token_hash FROM sessions").Scan(&stored); err != nil || stored == token || len(stored) != 64 {
		t.Fatalf("session row %q %v", stored, err)
	}
	if err := (PgStore{Pool: pool}).CreateSession(ctx, "expired", time.Now().Add(-time.Hour)); err != nil {
		t.Fatal(err)
	}
	if ok, _ := (PgStore{Pool: pool}).HasSession(ctx, "expired"); ok {
		t.Fatal("an expired session must not count")
	}
	// Changing signs every device out.
	next := "another long passphrase"
	t2, err := svc.Change(ctx, &p, &next, Cookie+"="+token, "c")
	if err != nil {
		t.Fatal(err)
	}
	if ok, _ := svc.IsAuthenticated(ctx, Cookie+"="+token); ok {
		t.Fatal("the old session must be gone")
	}
	if ok, _ := svc.IsAuthenticated(ctx, Cookie+"="+t2); !ok {
		t.Fatal("the new session must work")
	}
	rec, _ := (PgStore{Pool: pool}).GetPassphrase(ctx)
	if rec == nil || !passphrase.Verify(next, *rec) || passphrase.Verify(pass, *rec) {
		t.Fatal("the new passphrase must be stored")
	}
	if err := svc.Logout(ctx, Cookie+"="+t2); err != nil {
		t.Fatal(err)
	}
	if ok, _ := svc.IsAuthenticated(ctx, Cookie+"="+t2); ok {
		t.Fatal("logout must end the session")
	}
}
