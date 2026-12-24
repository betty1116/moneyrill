// Package db is the only door to the database: opening it, statements, transactions, the locks and rows as JSON. No
// other package may import a driver (seam_test.go checks that). While the server moves from PostgreSQL to SQLite
// (docs/plans/sqlite-storage.md) it opens either, and the SQL is written once for both wherever that is possible.
package db

import (
	"context"
	"fmt"
	"strings"

	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

// Rows is a result read one row at a time. Close it (reading to the end does too) and check Err.
type Rows interface {
	Next() bool
	Scan(dest ...any) error
	Close()
	Err() error
}

// Row is the first row of a result.
type Row interface{ Scan(dest ...any) error }

// Querier is the database or a transaction on it.
type Querier interface {
	// Exec returns how many rows the statement changed. Without arguments, sql may hold many statements.
	Exec(ctx context.Context, sql string, args ...any) (int64, error)
	Query(ctx context.Context, sql string, args ...any) (Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) Row
	statements() statements
}

// statements is what each engine does for the database and for a transaction.
type statements interface {
	exec(ctx context.Context, sql string, args []any) (int64, error)
	query(ctx context.Context, sql string, args []any) (Rows, error)
	queryRow(ctx context.Context, sql string, args []any) Row
	queryJSON(ctx context.Context, sql string, args []any) (pgjson.Rows, error)
	sqlite() bool
}

type engine interface {
	statements
	begin(ctx context.Context) (txn, error)
	lock(ctx context.Context, l Lock) (unlock func(), err error)
	tryLock(ctx context.Context, l Lock) (unlock func(), ok bool, err error)
	close()
}

// txn is a transaction, or a savepoint inside one.
type txn interface {
	statements
	begin(ctx context.Context) (txn, error)
	commit(ctx context.Context) error
	rollback(ctx context.Context) // does nothing after the commit
	lock(ctx context.Context, l Lock) error
	tryLock(ctx context.Context, l Lock) (bool, error)
}

type conn struct{ s statements }

func (c conn) statements() statements { return c.s }

func (c conn) Exec(ctx context.Context, sql string, args ...any) (int64, error) {
	return c.s.exec(ctx, sql, args)
}

func (c conn) Query(ctx context.Context, sql string, args ...any) (Rows, error) {
	return c.s.query(ctx, sql, args)
}

func (c conn) QueryRow(ctx context.Context, sql string, args ...any) Row {
	return c.s.queryRow(ctx, sql, args)
}

// DB is an open database, safe for concurrent use.
type DB struct {
	conn
	e engine
}

// Open opens the database at url: "sqlite:/path/to/file" (made when missing), or a PostgreSQL address, which connects
// on first use, so a wrong one shows up there.
func Open(ctx context.Context, url string) (*DB, error) {
	var e engine
	var err error
	if path, ok := strings.CutPrefix(url, "sqlite:"); ok {
		e, err = openSQLite(ctx, path)
	} else {
		e, err = openPostgres(ctx, url)
	}
	if err != nil {
		return nil, err
	}
	return &DB{conn{e}, e}, nil
}

// Close waits for statements in progress and closes every connection.
func (d *DB) Close() { d.e.close() }

// Tx is a transaction in progress.
type Tx struct {
	conn
	t txn
}

// Tx runs fn in a transaction: committed when fn returns nil, rolled back otherwise. Inside fn use only tx: SQLite has
// one writer, so a write through the DB would wait for this transaction forever.
func (d *DB) Tx(ctx context.Context, fn func(tx *Tx) error) error { return run(ctx, d.e.begin, fn) }

// Savepoint runs fn inside the transaction so that its failure undoes only what fn did.
func (t *Tx) Savepoint(ctx context.Context, fn func(tx *Tx) error) error {
	return run(ctx, t.t.begin, fn)
}

func run(ctx context.Context, begin func(context.Context) (txn, error), fn func(tx *Tx) error) error {
	t, err := begin(ctx)
	if err != nil {
		return err
	}
	defer t.rollback(context.WithoutCancel(ctx))
	if err := fn(&Tx{conn{t}, t}); err != nil {
		return err
	}
	return t.commit(ctx)
}

// Lock names work that must not run twice at once: with PostgreSQL in any process on the same database, with SQLite in
// this process (one server process opens the file).
type Lock int64

// The numbers never change: a server of an earlier version may be running on the same database.
const (
	LockSeed      Lock = 931875
	LockSync      Lock = 931877 // a sync and a disconnect
	LockRecompute Lock = 931878
	LockMigrate   Lock = 931879
)

// Lock waits for the lock and holds it until unlock is called.
func (d *DB) Lock(ctx context.Context, l Lock) (unlock func(), err error) { return d.e.lock(ctx, l) }

// TryLock is Lock without the wait: ok is false, and there is nothing to unlock, when another holds it.
func (d *DB) TryLock(ctx context.Context, l Lock) (unlock func(), ok bool, err error) {
	return d.e.tryLock(ctx, l)
}

// Lock waits for the lock and holds it until the transaction ends. Never wait for LockSync here: a sync holds it while
// it waits to write.
func (t *Tx) Lock(ctx context.Context, l Lock) error { return t.t.lock(ctx, l) }

// TryLock is Lock without the wait: false when another holds it.
func (t *Tx) TryLock(ctx context.Context, l Lock) (ok bool, err error) { return t.t.tryLock(ctx, l) }

// Pick is the SQL for the engine behind q, for the few statements that cannot be written once for both.
func Pick(q Querier, postgres, sqlite string) string {
	if q.statements().sqlite() {
		return sqlite
	}
	return postgres
}

// QueryJSON runs sql and returns the rows as the JSON the web and iPhone apps expect: numeric and bigint as strings,
// int and float as numbers, timestamps as ISO strings with milliseconds in UTC, JSON parsed, NULL as null. SQLite knows
// only text and numbers, so a column that is not text names its type after a colon: SELECT included AS "included:bool".
// The types are bool, int (a number), id (a whole number, as a string), time, date (as a time at midnight; CAST a date to
// text for YYYY-MM-DD) and json; PostgreSQL ignores them.
func QueryJSON(ctx context.Context, q Querier, sql string, args ...any) (pgjson.Rows, error) {
	return q.statements().queryJSON(ctx, sql, args)
}

// Fold is SQL for expr in lower case in any alphabet, to compare or sort names without regard to case.
func Fold(q Querier, expr string) string { return Pick(q, "lower(", "fold(") + expr + ")" }

// Contains is SQL for "expr has the text param in it", without regard to case in any alphabet.
func Contains(q Querier, expr, param string) string {
	return Pick(q, "strpos(", "instr(") + Fold(q, expr) + "," + Fold(q, param) + ")>0"
}

// In is SQL for "expr is one of the values of param", a []string or []int64 argument of any length.
func In(q Querier, expr, param string) string {
	return Pick(q, expr+"=ANY("+param+")", expr+" IN (SELECT value FROM json_each("+param+"))")
}

// Insert adds rows to a table given as "table(column,...)", many rows per statement.
func Insert(ctx context.Context, q Querier, into string, rows [][]any) error {
	const most = 500 // rows in one statement: SQLite takes at most 32766 values
	for len(rows) > 0 {
		n := min(most, len(rows))
		var sql strings.Builder
		sql.WriteString("INSERT INTO " + into + " VALUES ")
		var args []any
		for i, r := range rows[:n] {
			if i > 0 {
				sql.WriteByte(',')
			}
			for j, v := range r {
				args = append(args, v)
				sep := ","
				if j == 0 {
					sep = "("
				}
				fmt.Fprintf(&sql, "%s$%d", sep, len(args))
			}
			sql.WriteByte(')')
		}
		if _, err := q.Exec(ctx, sql.String(), args...); err != nil {
			return err
		}
		rows = rows[n:]
	}
	return nil
}

// TableExists is false in a database that was never migrated.
func TableExists(ctx context.Context, q Querier, name string) (ok bool, err error) {
	err = q.QueryRow(ctx, Pick(q, "SELECT to_regclass('public.'||$1) IS NOT NULL",
		"SELECT EXISTS(SELECT 1 FROM sqlite_schema WHERE type='table' AND name=$1)"), name).Scan(&ok)
	return ok, err
}

// Ident quotes a table or database name for use in SQL.
func Ident(name string) string { return `"` + strings.ReplaceAll(name, `"`, `""`) + `"` }

// IsUnique is true for an error about a value that must be unique and is taken.
func IsUnique(err error) bool { return postgresCode(err) == "23505" || sqliteUnique(err) }

// IsForeignKey is true for an error about a reference to a row that does not exist (or is still referenced).
func IsForeignKey(err error) bool { return postgresCode(err) == "23503" || sqliteForeignKey(err) }
