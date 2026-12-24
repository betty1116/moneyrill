package db_test

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
)

func TestSQLiteRowsAsJSON(t *testing.T) {
	d, ctx := dbtest.SQLite(t), context.Background()
	rows, err := db.QueryJSON(ctx, d, `SELECT 1 AS "i:int", 2 AS "big:id", '3.10' AS n, 'it''s' AS t, '2026-02-03T04:05:06.789999Z' AS "ts:time",
	  '{"k": [1]}' AS "j:json", NULL AS "nothing:time", 1 AS "ok:bool", $2 AS second, $1 AS first`, "a", "b")
	if err != nil {
		t.Fatal(err)
	}
	b, _ := rows.MarshalJSON()
	want := `[{"i":1,"big":"2","n":"3.10","t":"it's","ts":"2026-02-03T04:05:06.789Z","j":{"k":[1]},"nothing":null,"ok":true,"second":"b","first":"a"}]`
	if string(b) != want {
		t.Fatalf("got  %s\nwant %s", b, want)
	}
	// A type left out must fail, not answer 1 for true or a float for money.
	for _, sql := range []string{"SELECT 1 AS included", "SELECT 0.5 AS x", `SELECT 'x' AS "n:int"`} {
		if _, err := db.QueryJSON(ctx, d, sql); err == nil {
			t.Errorf("%s must fail", sql)
		}
	}
}

func TestTimesComeBackAsWritten(t *testing.T) {
	dbtest.Each(t, func(t *testing.T, d *db.DB) {
		ctx, at := context.Background(), time.Date(2026, 3, 1, 23, 30, 0, 123456000, time.FixedZone("", -5*3600))
		table(t, d, "db_test_time", db.Pick(d, "at timestamptz, none timestamptz", "at TEXT, none TEXT"))
		if _, err := d.Exec(ctx, "INSERT INTO db_test_time VALUES($1,$2)", at, (*time.Time)(nil)); err != nil {
			t.Fatal(err)
		}
		var got time.Time
		var pointer, none *time.Time
		if err := d.QueryRow(ctx, "SELECT at,at,none FROM db_test_time WHERE at<now() OR at>=now()").Scan(&got, &pointer, &none); err != nil || !got.Equal(at) || !pointer.Equal(at) || none != nil {
			t.Errorf("%v %v %v %v", got, pointer, none, err)
		}
	})
}

func TestInsertManyRows(t *testing.T) {
	dbtest.Each(t, func(t *testing.T, d *db.DB) {
		ctx := context.Background()
		table(t, d, "db_test_many", "id int, name text")
		var rows [][]any
		for i := range 1201 { // more than two statements' worth
			rows = append(rows, []any{i, "it's"})
		}
		if err := db.Insert(ctx, d, "db_test_many(id,name)", rows); err != nil {
			t.Fatal(err)
		}
		var n, sum int
		if err := d.QueryRow(ctx, "SELECT count(*),sum(id) FROM db_test_many WHERE name='it''s'").Scan(&n, &sum); err != nil || n != 1201 || sum != 1200*1201/2 {
			t.Errorf("%d rows, sum %d, %v", n, sum, err)
		}
	})
}

func TestReferencesAreEnforced(t *testing.T) {
	dbtest.Each(t, func(t *testing.T, d *db.DB) {
		ctx := context.Background()
		table(t, d, "db_test_parent", "id int PRIMARY KEY")
		table(t, d, "db_test_child", "parent int REFERENCES db_test_parent(id) ON DELETE RESTRICT")
		_, missing := d.Exec(ctx, "INSERT INTO db_test_child VALUES(1)")
		if _, err := d.Exec(ctx, "INSERT INTO db_test_parent VALUES(1); INSERT INTO db_test_child VALUES(1)"); err != nil {
			t.Fatal(err)
		}
		_, used := d.Exec(ctx, "DELETE FROM db_test_parent")
		for name, err := range map[string]error{"a missing parent": missing, "a parent in use": used} {
			if !db.IsForeignKey(err) || db.IsUnique(err) {
				t.Errorf("%s: %v", name, err)
			}
		}
	})
}

// A sync and the owner's edits at the same time: every write lands, and reading never waits for a write.
func TestSQLiteWritersTakeTurns(t *testing.T) {
	d, ctx := dbtest.SQLite(t), context.Background()
	table(t, d, "db_test_turns", "n int")
	if _, err := d.Exec(ctx, "INSERT INTO db_test_turns VALUES(0)"); err != nil {
		t.Fatal(err)
	}
	read := func(q db.Querier) (n int) {
		if err := q.QueryRow(ctx, "SELECT n FROM db_test_turns").Scan(&n); err != nil {
			t.Error(err)
		}
		return n
	}
	var wg sync.WaitGroup
	for range 8 {
		wg.Go(func() {
			for range 10 {
				if err := d.Tx(ctx, func(tx *db.Tx) error {
					_, err := tx.Exec(ctx, "UPDATE db_test_turns SET n=$1", read(tx)+1)
					return err
				}); err != nil {
					t.Error(err)
				}
			}
		})
	}
	wg.Wait()
	if n := read(d); n != 80 {
		t.Errorf("%d of 80 writes", n)
	}
	if err := d.Tx(ctx, func(tx *db.Tx) error {
		if _, err := tx.Exec(ctx, "UPDATE db_test_turns SET n=0"); err != nil {
			return err
		}
		if n := read(d); n != 80 {
			t.Errorf("a reader sees %d before the commit", n)
		}
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	// Writing through a query goes to the writer; one it does not recognise is refused, never run beside it.
	var n int
	if err := d.QueryRow(ctx, "UPDATE db_test_turns SET n=5 RETURNING n").Scan(&n); err != nil || n != 5 {
		t.Errorf("RETURNING: %d %v", n, err)
	}
	if err := d.QueryRow(ctx, "WITH x AS (SELECT 6 AS n) UPDATE db_test_turns SET n=(SELECT n FROM x) RETURNING n").Scan(&n); err == nil || read(d) != 5 {
		t.Errorf("a hidden write: %v", err)
	}
}

func TestSQLiteFile(t *testing.T) {
	ctx, path := context.Background(), filepath.Join(t.TempDir(), "a folder #1?.db")
	d := dbtest.OpenURL(t, "sqlite:"+path)
	if _, err := d.Exec(ctx, "CREATE TABLE x(n int); INSERT INTO x VALUES(1)"); err != nil {
		t.Fatal(err)
	}
	for _, f := range []string{path, path + "-wal", path + "-shm"} { // only the owner may read them
		if st, err := os.Stat(f); err != nil || st.Mode().Perm() != 0o600 {
			t.Errorf("%s: %v %v", filepath.Base(f), st, err)
		}
	}
	again := dbtest.OpenURL(t, "sqlite:"+path)
	var n int
	if err := again.QueryRow(ctx, "SELECT n FROM x").Scan(&n); err != nil || n != 1 {
		t.Errorf("%d %v", n, err)
	}
	if _, err := db.Open(ctx, "sqlite:"+filepath.Join(t.TempDir(), "missing", "x.db")); err == nil {
		t.Error("a missing folder must fail")
	}
	if err := os.WriteFile(path+"2", []byte(strings.Repeat("not a database ", 100)), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := db.Open(ctx, "sqlite:"+path+"2"); err == nil {
		t.Error("another kind of file must fail")
	}
}
