package db_test

import (
	"context"
	"errors"
	"path/filepath"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
)

func TestQueryAgainstDatabase(t *testing.T) {
	ctx := context.Background()
	pool := dbtest.Open(t)
	rows, err := db.QueryJSON(ctx, pool, `SELECT 1::int4 AS i, 2::int8 AS big, 3.10::numeric AS n, 'x'::text AS t, DATE '2026-02-03' AS d,
	  '2026-02-03 04:05:06.789+00'::timestamptz AS ts, '{"k":[1]}'::jsonb AS j, NULL::text AS nothing, true AS ok, 'it''s' AS q`)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := rows.MarshalJSON()
	want := `[{"i":1,"big":"2","n":"3.10","t":"x","d":"2026-02-03T00:00:00.000Z","ts":"2026-02-03T04:05:06.789Z","j":{"k":[1]},"nothing":null,"ok":true,"q":"it's"}]`
	if string(b) != want {
		t.Fatalf("got  %s\nwant %s", b, want)
	}
}

// table makes a table for one test and drops it afterwards: the other tests share this database.
func table(t *testing.T, d *db.DB, name, columns string) {
	t.Helper()
	ctx := context.Background()
	if _, err := d.Exec(ctx, "DROP TABLE IF EXISTS "+name+"; CREATE TABLE "+name+"("+columns+")"); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _, _ = d.Exec(ctx, "DROP TABLE "+name) })
}

func TestTransactionsAndSavepoints(t *testing.T) { dbtest.Each(t, transactionsAndSavepoints) }

func transactionsAndSavepoints(t *testing.T, d *db.DB) {
	ctx, no := context.Background(), errors.New("no")
	table(t, d, "db_test_tx", "id int PRIMARY KEY")
	insert := func(q db.Querier, id int) error {
		n, err := q.Exec(ctx, "INSERT INTO db_test_tx VALUES($1)", id)
		if err == nil && n != 1 {
			t.Errorf("rows changed: %d", n)
		}
		return err
	}
	sum := func() (n int) {
		if err := d.QueryRow(ctx, "SELECT coalesce(sum(id),0) FROM db_test_tx").Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	// A failed savepoint, even after an error from the database, undoes only its own part.
	err := d.Tx(ctx, func(tx *db.Tx) error {
		if err := insert(tx, 1); err != nil {
			return err
		}
		if err := tx.Savepoint(ctx, func(sp *db.Tx) error {
			if err := insert(sp, 2); err != nil {
				return err
			}
			return insert(sp, 1)
		}); !db.IsUnique(err) || db.IsForeignKey(err) {
			t.Errorf("a duplicate: %v", err)
		}
		return tx.Savepoint(ctx, func(sp *db.Tx) error { return insert(sp, 4) })
	})
	if err != nil || sum() != 5 {
		t.Errorf("committed %d, %v", sum(), err)
	}
	// An error or a panic rolls everything back, and the connection is given back.
	for range 20 {
		if err := d.Tx(ctx, func(tx *db.Tx) error { _ = insert(tx, 8); return no }); err != no {
			t.Fatal(err)
		}
		func() {
			defer func() { _ = recover() }()
			_ = d.Tx(ctx, func(tx *db.Tx) error { _ = insert(tx, 16); panic(no) })
		}()
	}
	if sum() != 5 {
		t.Errorf("rolled back: %d", sum())
	}
	if err := d.QueryRow(ctx, "SELECT id FROM db_test_tx WHERE id=99").Scan(new(int)); !errors.Is(err, db.ErrNoRows) {
		t.Errorf("nothing found: %v", err)
	}
}

func TestLocksKeepOthersOut(t *testing.T) {
	t.Run("postgres", func(t *testing.T) { locksKeepOthersOut(t, dbtest.Open(t), dbtest.Open(t)) }) // as two processes would be
	t.Run("sqlite", func(t *testing.T) {
		url := "sqlite:" + filepath.Join(t.TempDir(), "test.db")
		locksKeepOthersOut(t, dbtest.OpenURL(t, url), dbtest.OpenURL(t, url))
	})
}

func locksKeepOthersOut(t *testing.T, d, other *db.DB) {
	ctx := context.Background()
	try := func(want bool) {
		t.Helper()
		unlock, ok, err := other.TryLock(ctx, db.LockSync)
		if err != nil || ok != want {
			t.Fatalf("got the lock: %v %v, want %v", ok, err, want)
		}
		if ok {
			unlock()
		}
		if err := other.Tx(ctx, func(tx *db.Tx) error {
			ok, err := tx.TryLock(ctx, db.LockSync)
			if ok != want {
				t.Errorf("in a transaction: %v", ok)
			}
			return err
		}); err != nil {
			t.Fatal(err)
		}
	}
	unlock, err := d.Lock(ctx, db.LockSync)
	if err != nil {
		t.Fatal(err)
	}
	try(false)
	if u, ok, err := other.TryLock(ctx, db.LockSeed); err != nil || !ok {
		t.Errorf("another lock is free: %v", err)
	} else {
		u()
	}
	waited := make(chan func())
	go func() { u, _ := other.Lock(ctx, db.LockSync); waited <- u }()
	select {
	case <-waited:
		t.Fatal("Lock must wait")
	case <-time.After(100 * time.Millisecond):
	}
	unlock()
	(<-waited)()
	try(true)
	if err := d.Tx(ctx, func(tx *db.Tx) error {
		if err := tx.Lock(ctx, db.LockSync); err != nil {
			return err
		}
		_, ok, err := other.TryLock(ctx, db.LockSync) // not a second transaction: SQLite has one writer
		if ok {
			t.Error("a transaction's lock must keep others out")
		}
		return err
	}); err != nil {
		t.Fatal(err)
	}
	try(true) // the end of the transaction gives it back
}

func TestTableNames(t *testing.T) {
	d, ctx := dbtest.Open(t), context.Background()
	table(t, d, "db_test_names", "id int")
	for name, want := range map[string]bool{"db_test_names": true, "db_test_missing": false} {
		if ok, err := db.TableExists(ctx, d, name); err != nil || ok != want {
			t.Errorf("%s: %v %v", name, ok, err)
		}
	}
	if db.Ident(`a"b`) != `"a""b"` {
		t.Error(db.Ident(`a"b`))
	}
}
