package auth

import (
	"context"
	"encoding/json"
	"sync"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
	"github.com/betty1116/moneyrill/src/server/internal/passphrase"
)

func TestDBStoreAndService(t *testing.T) { dbtest.Each(t, dbStoreAndService) }

func dbStoreAndService(t *testing.T, pool *db.DB) {
	ctx := context.Background()
	if err := migrate.Run(ctx, pool, "sandbox", false); err != nil {
		t.Fatal(err)
	}
	svc := New(DBStore{DB: pool}, 0)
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
	// The row is exactly the record every version has written: {salt, hash, N, r, p}.
	var raw []byte
	var record map[string]any
	if err := pool.QueryRow(ctx, `SELECT value FROM settings WHERE key='auth_passphrase'`).Scan(&raw); err != nil || json.Unmarshal(raw, &record) != nil || len(record) != 5 {
		t.Fatalf("%d keys, %v", len(record), err)
	}
	if _, err := svc.Setup(ctx, &p, "c"); err == nil || err.(*Error).Status != 409 {
		t.Fatalf("second setup: %v", err)
	}
	// Only the hash of the token is stored; an expired session does not count.
	var stored string
	if err := pool.QueryRow(ctx, "SELECT token_hash FROM sessions").Scan(&stored); err != nil || stored == token || len(stored) != 64 {
		t.Fatalf("session row %q %v", stored, err)
	}
	if err := (DBStore{DB: pool}).CreateSession(ctx, "expired", time.Now().Add(-time.Hour)); err != nil {
		t.Fatal(err)
	}
	if ok, _ := (DBStore{DB: pool}).HasSession(ctx, "expired"); ok {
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
	rec, _ := (DBStore{DB: pool}).GetPassphrase(ctx)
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

// First-run setup on the real table: of two setups at once exactly one wins, and it is never overwritten.
func TestRacingSetupsKeepTheFirstPassphrase(t *testing.T) { dbtest.Each(t, racingSetups) }

func racingSetups(t *testing.T, pool *db.DB) {
	ctx := context.Background()
	if err := migrate.Run(ctx, pool, "sandbox", false); err != nil {
		t.Fatal(err)
	}
	store := DBStore{DB: pool}
	var recs [2]*passphrase.Record
	for i, p := range []string{"first long passphrase", "second long passphrase"} {
		var err error
		if recs[i], err = passphrase.Hash(p); err != nil {
			t.Fatal(err)
		}
	}
	var won [2]bool
	var wg sync.WaitGroup
	for i := range recs {
		wg.Add(1)
		go func() {
			defer wg.Done()
			var err error
			if won[i], err = store.CreatePassphrase(ctx, *recs[i]); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if won[0] == won[1] {
		t.Fatalf("exactly one must win: %v", won)
	}
	winner, loser := recs[0], recs[1]
	if won[1] {
		winner, loser = loser, winner
	}
	if again, err := store.CreatePassphrase(ctx, *loser); err != nil || again {
		t.Errorf("a later setup must not overwrite: %v %v", again, err)
	}
	if got, err := store.GetPassphrase(ctx); err != nil || got == nil || *got != *winner {
		t.Errorf("the winner is kept: %+v %v", got, err)
	}
}

// moneyrill-server forget-passphrase, while the server runs.
func TestForgetOpensFirstRunSetupAgain(t *testing.T) {
	dbtest.Each(t, func(t *testing.T, pool *db.DB) {
		ctx, s := context.Background(), DBStore{DB: pool}
		if err := migrate.Run(ctx, pool, "sandbox", false); err != nil {
			t.Fatal(err)
		}
		if _, err := s.CreatePassphrase(ctx, passphrase.Record{Salt: "a", Hash: "b"}); err != nil {
			t.Fatal(err)
		}
		if err := s.CreateSession(ctx, "made-up", time.Now().Add(time.Hour)); err != nil {
			t.Fatal(err)
		}
		if err := s.Forget(ctx); err != nil {
			t.Fatal(err)
		}
		if rec, err := s.GetPassphrase(ctx); err != nil || rec != nil {
			t.Errorf("the passphrase is still there: %v", err)
		}
		if ok, err := s.HasSession(ctx, "made-up"); err != nil || ok {
			t.Errorf("a session is still there: %v", err)
		}
		if created, err := s.CreatePassphrase(ctx, passphrase.Record{Salt: "c", Hash: "d"}); err != nil || !created {
			t.Errorf("a new one must be accepted: %v", err)
		}
	})
}
