// Package convert copies a Moneyrill PostgreSQL database into a new SQLite file and proves that nothing was lost: every
// value of every row is read back from the file and compared with the source. It only reads the source.
package convert

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strconv"
	"strings"
	"time"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
)

// skipped tables are not copied. Each engine has its own migrations; the source's are checked instead.
var skipped = map[string]bool{"schema_migrations": true}

// jobQueue is the schema of pg-boss, which ran the Node server's sync schedule: when to sync next, which it took from
// the settings each time it started, and the log of those runs. Nothing in it is the owner's.
const jobQueue = "pgboss"

// kind is how a PostgreSQL type is copied and compared. The comparison asks PostgreSQL in another way than the copy did,
// so that a mistake in the one does not hide in the other.
type kind struct {
	copy    string                       // SQL for the text to store; %s is the column
	compare string                       // SQL for the text to compare with
	stored  func(string) (string, error) // the stored text in the form of compare
}

func same(s string) (string, error) { return s, nil }

var kinds = map[string]kind{
	"text":    {"%s", "%s", same},
	"numeric": {"CAST(%s AS text)", "CAST(%s AS text)", same}, // printed with all its decimals, as SQLite stores it
	"int4":    {"CAST(%s AS text)", "CAST(%s AS text)", same},
	"int8":    {"CAST(%s AS text)", "CAST(%s AS text)", same},
	"bool": {"CAST(CAST(%s AS int) AS text)", "CAST(%s AS text)", func(s string) (string, error) {
		return map[string]string{"1": "true", "0": "false"}[s], nil
	}},
	"date": {"to_char(%s,'YYYY-MM-DD')", "CAST(%s - DATE '1970-01-01' AS text)", func(s string) (string, error) {
		t, err := time.Parse(time.DateOnly, s)
		return strconv.FormatInt(t.Unix()/86400, 10), err
	}},
	"timestamptz": {`to_char(%s AT TIME ZONE 'UTC','YYYY-MM-DD"T"HH24:MI:SS.US"Z"')`, "CAST(CAST(extract(epoch FROM %s)*1000000 AS bigint) AS text)", func(s string) (string, error) {
		t, err := time.Parse("2006-01-02T15:04:05.000000Z", s)
		return strconv.FormatInt(t.UnixMicro(), 10), err
	}},
	"jsonb": {"CAST(%s AS text)", "CAST(%s AS text)", same}, // compared by content
}

type column struct{ name, typ string }

type table struct {
	name    string
	columns []column
	key     []string // the primary key
}

// ToSQLite writes the database src into a new file at path, and returns the number of rows of each table. The file
// appears only when everything in it was compared; an existing one is never overwritten.
func ToSQLite(ctx context.Context, src *db.DB, path string, check func(*db.DB) error) (map[string]int64, error) {
	if db.Pick(src, "postgres", "") == "" {
		return nil, errors.New("the database to convert is not PostgreSQL")
	}
	if _, err := os.Lstat(path); !errors.Is(err, os.ErrNotExist) {
		return nil, fmt.Errorf("%s is already there: the converter never overwrites a file", path)
	}
	scratch := path + ".converting"
	db.RemoveFiles(scratch) // of a conversion that was cut off
	defer db.RemoveFiles(scratch)
	var counts map[string]int64
	// One transaction, so all tables are from the same moment, that cannot write.
	err := src.Tx(ctx, func(tx *db.Tx) error {
		if _, err := tx.Exec(ctx, "SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY"); err != nil {
			return err
		}
		if err := upToDate(ctx, tx); err != nil {
			return err
		}
		var environment string
		if err := tx.QueryRow(ctx, "SELECT value #>> '{}' FROM settings WHERE key='environment'").Scan(&environment); err != nil {
			return errors.New("this is not a Moneyrill database: it has no environment")
		}
		tables, err := write(ctx, tx, scratch, environment)
		if err != nil {
			return err
		}
		// Opened again, to read what is in the file.
		d, err := db.Open(ctx, "sqlite:"+scratch)
		if err != nil {
			return err
		}
		defer d.Close()
		if err := d.Check(ctx); err != nil {
			return err
		}
		if counts, err = compare(ctx, tx, d, tables); err != nil {
			return err
		}
		if check != nil {
			return check(d)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	if fi, err := os.Stat(scratch + "-wal"); err == nil && fi.Size() > 0 {
		return nil, errors.New("the new file was not closed properly")
	}
	if err := os.Link(scratch, path); err != nil { // unlike a rename it fails when path appeared meanwhile
		return nil, err
	}
	return counts, db.SyncDir(filepath.Dir(path))
}

// upToDate refuses a source with other migrations than this version knows.
func upToDate(ctx context.Context, src db.Querier) error {
	want := map[string]string{}
	const dir = "src/server/migrations"
	files, err := moneyrill.Migrations.ReadDir(dir)
	if err != nil {
		return err
	}
	for _, f := range files {
		b, err := moneyrill.Migrations.ReadFile(dir + "/" + f.Name())
		if err != nil {
			return err
		}
		want[f.Name()] = migrate.Checksum(string(b))
	}
	got := map[string]string{}
	err = each(ctx, src, "SELECT version, checksum FROM schema_migrations", 2, func(r []*string) error {
		got[*r[0]] = *r[1]
		return nil
	})
	if err != nil {
		return fmt.Errorf("this is not a Moneyrill database: %w", err)
	}
	if !reflect.DeepEqual(want, got) {
		return fmt.Errorf("the database has %d migrations and this version knows %d, or they differ: use the version that belongs to it", len(got), len(want))
	}
	return nil
}

func each(ctx context.Context, q db.Querier, sql string, columns int, fn func([]*string) error, args ...any) error {
	rows, err := q.Query(ctx, sql, args...)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		r, err := scan(rows, columns)
		if err != nil {
			return err
		}
		if err := fn(r); err != nil {
			return err
		}
	}
	return rows.Err()
}

func scan(rows db.Rows, columns int) ([]*string, error) {
	r, dest := make([]*string, columns), make([]any, columns)
	for i := range r {
		dest[i] = &r[i]
	}
	return r, rows.Scan(dest...)
}

// plan lists what to copy. A table or column that only one side has, or a type nobody thought of, is an error: it would
// be lost without a word.
func plan(ctx context.Context, src, dst db.Querier) ([]table, error) {
	var tables []table
	err := each(ctx, src, `SELECT n.nspname||'.'||c.relname, c.relkind::text FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE c.relkind IN ('r','p','v','m','f') AND n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%' ORDER BY 1`, 2, func(r []*string) error {
		if strings.HasPrefix(*r[0], jobQueue+".") {
			return nil
		}
		name, public := strings.CutPrefix(*r[0], "public.")
		if !public || *r[1] != "r" {
			return fmt.Errorf("the converter does not know %s", *r[0])
		}
		if !skipped[name] {
			tables = append(tables, table{name: name})
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	var there []string
	if err := each(ctx, dst, "SELECT name FROM sqlite_schema WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name", 1, func(r []*string) error {
		if !skipped[*r[0]] {
			there = append(there, *r[0])
		}
		return nil
	}); err != nil {
		return nil, err
	}
	for i := range tables {
		t := &tables[i]
		at := slices.Index(there, t.name)
		if at < 0 {
			return nil, fmt.Errorf("the converter does not know the table %s", t.name)
		}
		there = slices.Delete(there, at, at+1)
		var known []string
		if err := each(ctx, dst, "SELECT name, CAST(pk AS TEXT) FROM pragma_table_info($1) ORDER BY pk", 2, func(r []*string) error {
			known = append(known, *r[0])
			if *r[1] != "0" {
				t.key = append(t.key, *r[0])
			}
			return nil
		}, t.name); err != nil {
			return nil, err
		}
		if err := each(ctx, src, "SELECT column_name, udt_name FROM information_schema.columns WHERE table_schema='public' AND table_name=$1 ORDER BY ordinal_position", 2, func(r []*string) error {
			c := column{*r[0], *r[1]}
			if _, ok := kinds[c.typ]; !ok {
				return fmt.Errorf("the converter does not know the type %s of %s.%s", c.typ, t.name, c.name)
			}
			at := slices.Index(known, c.name)
			if at < 0 {
				return fmt.Errorf("the converter does not know the column %s.%s", t.name, c.name)
			}
			known = slices.Delete(known, at, at+1)
			t.columns = append(t.columns, c)
			return nil
		}, t.name); err != nil {
			return nil, err
		}
		if len(known) > 0 {
			return nil, fmt.Errorf("the database lacks the column %s.%s", t.name, known[0])
		}
		if len(t.key) == 0 {
			return nil, fmt.Errorf("the table %s has no primary key to compare its rows by", t.name)
		}
	}
	if len(there) > 0 {
		return nil, fmt.Errorf("the database lacks the table %s", there[0])
	}
	return tables, nil
}

func (t table) list(expr func(column) string) string {
	var out []string
	for _, c := range t.columns {
		out = append(out, expr(c))
	}
	return strings.Join(out, ",")
}

func write(ctx context.Context, src *db.Tx, path, environment string) ([]table, error) {
	d, err := db.Open(ctx, "sqlite:"+path)
	if err != nil {
		return nil, err
	}
	defer d.Close()
	if err := migrate.Run(ctx, d, environment, false); err != nil {
		return nil, err
	}
	var tables []table
	err = d.Tx(ctx, func(dst *db.Tx) error {
		if tables, err = plan(ctx, src, dst); err != nil {
			return err
		}
		if _, err := dst.Exec(ctx, "PRAGMA defer_foreign_keys=ON"); err != nil { // checked when all tables are in
			return err
		}
		// The triggers would add an observation for each balance; the observations are copied themselves.
		var names, triggers []string
		if err := each(ctx, dst, "SELECT name, sql FROM sqlite_schema WHERE type='trigger'", 2, func(r []*string) error {
			names, triggers = append(names, *r[0]), append(triggers, *r[1])
			return nil
		}); err != nil {
			return err
		}
		for _, n := range names {
			if _, err := dst.Exec(ctx, "DROP TRIGGER "+db.Ident(n)); err != nil {
				return err
			}
		}
		for _, t := range tables { // the built-in categories come from the source, as the owner left them
			if _, err := dst.Exec(ctx, "DELETE FROM "+db.Ident(t.name)); err != nil {
				return err
			}
		}
		for _, t := range tables {
			if err := copyTable(ctx, src, dst, t); err != nil {
				return fmt.Errorf("copying %s: %w", t.name, err)
			}
		}
		for _, sql := range triggers {
			if _, err := dst.Exec(ctx, sql); err != nil {
				return err
			}
		}
		return nil
	})
	return tables, err
}

func copyTable(ctx context.Context, src, dst *db.Tx, t table) error {
	into := db.Ident(t.name) + "(" + t.list(func(c column) string { return db.Ident(c.name) }) + ")"
	var batch [][]any
	flush := func() error {
		err := db.Insert(ctx, dst, into, batch)
		batch = batch[:0]
		return err
	}
	err := each(ctx, src, "SELECT "+t.list(func(c column) string { return fmt.Sprintf(kinds[c.typ].copy, db.Ident(c.name)) })+" FROM "+db.Ident(t.name), len(t.columns), func(r []*string) error {
		row := make([]any, len(r))
		for i, v := range r {
			if v == nil {
				continue
			}
			row[i] = *v
			switch t.columns[i].typ {
			case "int4", "int8", "bool":
				n, err := strconv.ParseInt(*v, 10, 64)
				if err != nil {
					return err
				}
				row[i] = n
			case "jsonb":
				var b bytes.Buffer
				if err := json.Compact(&b, []byte(*v)); err != nil {
					return err
				}
				row[i] = b.String()
			}
		}
		if batch = append(batch, row); len(batch) == 500 {
			return flush()
		}
		return nil
	})
	if err != nil {
		return err
	}
	if err := flush(); err != nil {
		return err
	}
	return copySequence(ctx, src, dst, t)
}

// copySequence makes new ids go on where PostgreSQL would have, so the id of a deleted row is not used again.
func copySequence(ctx context.Context, src, dst *db.Tx, t table) error {
	if !slices.Contains(t.columns, column{"id", "int8"}) {
		return nil
	}
	var last int64
	if err := src.QueryRow(ctx, `SELECT greatest((SELECT coalesce(max(id),0) FROM `+db.Ident(t.name)+`),
      coalesce(pg_sequence_last_value(pg_get_serial_sequence('public.'||$1,'id')::regclass),0))`, t.name).Scan(&last); err != nil {
		return err
	}
	if _, err := dst.Exec(ctx, "DELETE FROM sqlite_sequence WHERE name=$1", t.name); err != nil {
		return err
	}
	_, err := dst.Exec(ctx, "INSERT INTO sqlite_sequence(name,seq) VALUES($1,$2)", t.name, last)
	return err
}

// compare reads both databases row by row in the order of the primary key. Its errors name the place, never a value.
func compare(ctx context.Context, src, dst db.Querier, tables []table) (map[string]int64, error) {
	counts := map[string]int64{}
	for _, t := range tables {
		n, err := compareTable(ctx, src, dst, t)
		if err != nil {
			return nil, fmt.Errorf("comparing %s: %w", t.name, err)
		}
		counts[t.name] = n
	}
	return counts, nil
}

func compareTable(ctx context.Context, src, dst db.Querier, t table) (int64, error) {
	var pgOrder, liteOrder []string
	for _, k := range t.key {
		q := db.Ident(t.name) + "." + db.Ident(k) // the column, not its text in the SELECT list
		liteOrder = append(liteOrder, q)
		if slices.Contains(t.columns, column{k, "text"}) {
			q += ` COLLATE "C"` // by byte, as SQLite
		}
		pgOrder = append(pgOrder, q)
	}
	want, err := src.Query(ctx, "SELECT "+t.list(func(c column) string { return fmt.Sprintf(kinds[c.typ].compare, db.Ident(c.name)) })+
		" FROM "+db.Ident(t.name)+" ORDER BY "+strings.Join(pgOrder, ","))
	if err != nil {
		return 0, err
	}
	defer want.Close()
	got, err := dst.Query(ctx, "SELECT "+t.list(func(c column) string { return "CAST(" + db.Ident(c.name) + " AS TEXT)" })+
		" FROM "+db.Ident(t.name)+" ORDER BY "+strings.Join(liteOrder, ","))
	if err != nil {
		return 0, err
	}
	defer got.Close()
	for n := int64(0); ; n++ {
		w, g := want.Next(), got.Next()
		if !w || !g {
			if err := errors.Join(want.Err(), got.Err()); err != nil {
				return 0, err
			}
			if w != g {
				return 0, fmt.Errorf("one database has more rows than the other (they agree on %d)", n)
			}
			return n, nil
		}
		a, err := scan(want, len(t.columns))
		if err != nil {
			return 0, err
		}
		b, err := scan(got, len(t.columns))
		if err != nil {
			return 0, err
		}
		for i, c := range t.columns {
			if !equal(c.typ, a[i], b[i]) {
				return 0, fmt.Errorf("row %d, column %s is not the same", n+1, c.name)
			}
		}
	}
}

func equal(typ string, want, stored *string) bool {
	if want == nil || stored == nil {
		return want == stored
	}
	if typ == "jsonb" {
		var a, b any
		return decode(*want, &a) && decode(*stored, &b) && reflect.DeepEqual(a, b)
	}
	got, err := kinds[typ].stored(*stored)
	return err == nil && got == *want
}

func decode(s string, into *any) bool {
	d := json.NewDecoder(strings.NewReader(s))
	d.UseNumber() // no number is rounded before it is compared
	return d.Decode(into) == nil
}
