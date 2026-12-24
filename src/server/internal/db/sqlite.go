package db

import (
	"bytes"
	"context"
	"database/sql"
	"database/sql/driver"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"

	"modernc.org/sqlite"

	"github.com/betty1116/moneyrill/src/server/internal/pgjson"
)

// sqliteTime is how a timestamp is stored: UTC, always 27 characters, so text order is time order.
const sqliteTime = "2006-01-02T15:04:05.000000Z"

func init() {
	// now() as in PostgreSQL, so the SQL is the same for both. (The schema's defaults use SQLite's own functions, so
	// that other SQLite tools can still write to the file.)
	sqlite.MustRegisterScalarFunction("now", 0, func(*sqlite.FunctionContext, []driver.Value) (driver.Value, error) {
		return time.Now().UTC().Format(sqliteTime), nil
	})
	// SQLite's own lower() knows only A to Z.
	sqlite.MustRegisterDeterministicScalarFunction("fold", 1, func(_ *sqlite.FunctionContext, args []driver.Value) (driver.Value, error) {
		if s, ok := args[0].(string); ok {
			return strings.ToLower(s), nil
		}
		return args[0], nil
	})
}

// liteDriver is what a pool and a transaction of database/sql share.
type liteDriver interface {
	ExecContext(ctx context.Context, sql string, args ...any) (sql.Result, error)
	QueryContext(ctx context.Context, sql string, args ...any) (*sql.Rows, error)
	QueryRowContext(ctx context.Context, sql string, args ...any) *sql.Row
}

type liteStatements struct{ write, read liteDriver }

func (liteStatements) sqlite() bool { return true }

// forQuery is the writer for INSERT ... RETURNING and the like. The readers refuse to write, so a statement this
// misses fails instead of going around the one writer.
func (s liteStatements) forQuery(sql string) liteDriver {
	word, _, _ := strings.Cut(strings.TrimSpace(sql), " ")
	switch strings.ToUpper(word) {
	case "INSERT", "UPDATE", "DELETE":
		return s.write
	}
	return s.read
}

func liteArgs(args []any) []any {
	out := make([]any, len(args))
	for i, a := range args {
		switch v := a.(type) {
		case time.Time:
			a = v.UTC().Format(sqliteTime)
		case *time.Time:
			a = nil
			if v != nil {
				a = v.UTC().Format(sqliteTime)
			}
		case []string: // for In
			a = jsonList(v)
		case []int64:
			a = jsonList(v)
		}
		out[i] = a
	}
	return out
}

func jsonList[T any](v []T) string {
	if v == nil {
		return "[]"
	}
	b, _ := json.Marshal(v)
	return string(b)
}

func (s liteStatements) exec(ctx context.Context, sql string, args []any) (int64, error) {
	r, err := s.write.ExecContext(ctx, sql, liteArgs(args)...)
	if err != nil {
		return 0, err
	}
	return r.RowsAffected()
}

func (s liteStatements) query(ctx context.Context, sql string, args []any) (Rows, error) {
	rows, err := s.forQuery(sql).QueryContext(ctx, sql, liteArgs(args)...)
	if err != nil {
		return nil, err
	}
	return liteRows{rows}, nil
}

func (s liteStatements) queryRow(ctx context.Context, sql string, args []any) Row {
	return liteRow{s.forQuery(sql).QueryRowContext(ctx, sql, liteArgs(args)...)}
}

type liteRows struct{ *sql.Rows }

func (r liteRows) Close()                 { _ = r.Rows.Close() }
func (r liteRows) Scan(dest ...any) error { return r.Rows.Scan(liteDest(dest)...) }

type liteRow struct{ *sql.Row }

func (r liteRow) Scan(dest ...any) error {
	err := r.Row.Scan(liteDest(dest)...)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNoRows
	}
	return err
}

func liteDest(dest []any) []any {
	out := make([]any, len(dest))
	for i, d := range dest {
		switch p := d.(type) {
		case *time.Time:
			d = scanTime(func(t *time.Time) error {
				if t == nil {
					return errors.New("cannot read NULL as a time")
				}
				*p = *t
				return nil
			})
		case **time.Time:
			d = scanTime(func(t *time.Time) error { *p = t; return nil })
		}
		out[i] = d
	}
	return out
}

// scanTime reads a stored timestamp or date.
type scanTime func(*time.Time) error

func (set scanTime) Scan(v any) error {
	if v == nil {
		return set(nil)
	}
	s, _ := v.(string)
	t, err := time.Parse(sqliteTime, s)
	if err != nil {
		if t, err = time.Parse(time.DateOnly, s); err != nil {
			return fmt.Errorf("not a stored time: %v", v)
		}
	}
	return set(&t)
}

func (s liteStatements) queryJSON(ctx context.Context, sql string, args []any) (pgjson.Rows, error) {
	rows, err := s.forQuery(sql).QueryContext(ctx, sql, liteArgs(args)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	names, err := rows.Columns()
	if err != nil {
		return nil, err
	}
	types := make([]string, len(names))
	for i, n := range names {
		names[i], types[i], _ = strings.Cut(n, ":")
	}
	vals, dest := make([]any, len(names)), make([]any, len(names))
	for i := range vals {
		dest[i] = &vals[i]
	}
	out := pgjson.Rows{}
	for rows.Next() {
		if err := rows.Scan(dest...); err != nil {
			return nil, err
		}
		var r pgjson.Row
		for i, v := range vals {
			if v, err = liteJSON(types[i], v); err != nil {
				return nil, fmt.Errorf("column %s: %w", names[i], err)
			}
			r.Set(names[i], v)
		}
		out = append(out, r)
	}
	return out, rows.Err()
}

func liteJSON(typ string, v any) (any, error) {
	if v == nil {
		return nil, nil
	}
	n, isInt := v.(int64)
	s, isText := v.(string)
	switch {
	case typ == "" && isText:
		return s, nil
	case typ == "bool" && isInt:
		return n != 0, nil
	case typ == "int" && isInt:
		return n, nil
	case typ == "id" && isInt:
		return strconv.FormatInt(n, 10), nil
	case typ == "time" && isText:
		t, err := time.Parse(sqliteTime, s)
		if err != nil {
			return nil, err
		}
		return t.Format(isoMs), nil
	case typ == "date" && isText:
		t, err := time.Parse(time.DateOnly, s)
		if err != nil {
			return nil, err
		}
		return t.Format(isoMs), nil
	case typ == "json" && isText:
		var b bytes.Buffer
		if err := json.Compact(&b, []byte(s)); err != nil {
			return nil, err
		}
		return json.RawMessage(b.Bytes()), nil
	}
	return nil, fmt.Errorf(`a value of type %T needs its type in the query, as in AS "name:int" (it says %q)`, v, typ)
}

// liteEngine is one connection that writes and several that read. Readers never wait for the writer (WAL).
type liteEngine struct {
	liteStatements
	writer, reader *sql.DB
	path           string
}

func openSQLite(ctx context.Context, path string) (engine, error) {
	path, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	// Made here so that only the owner can read it; SQLite gives its -wal and -shm files the same permissions.
	f, err := os.OpenFile(path, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return nil, err
	}
	if err := f.Close(); err != nil {
		return nil, err
	}
	open := func(conns int, q url.Values, pragmas ...string) *sql.DB {
		q["_pragma"] = append([]string{"busy_timeout(10000)", "foreign_keys(1)"}, pragmas...)
		d, err2 := sql.Open("sqlite", "file:"+(&url.URL{Path: path}).EscapedPath()+"?"+q.Encode())
		if err2 != nil {
			err = err2
			return nil
		}
		d.SetMaxOpenConns(conns)
		d.SetMaxIdleConns(conns)
		return d
	}
	// FULL and fullfsync: what was committed survives a power cut, on macOS too.
	w := open(1, url.Values{"_txlock": {"immediate"}}, "journal_mode(WAL)", "synchronous(FULL)", "fullfsync(1)")
	r := open(8, url.Values{}, "query_only(1)")
	if err != nil {
		return nil, err
	}
	e := liteEngine{liteStatements{w, r}, w, r, path}
	if err := w.PingContext(ctx); err != nil { // the first connection sets WAL, before any reader
		e.close()
		return nil, fmt.Errorf("open %s: %w", filepath.Base(path), err)
	}
	return e, nil
}

func (e liteEngine) close() {
	_ = e.reader.Close()
	_ = e.writer.Close() // last, so that it folds the WAL back into the file
}

func (e liteEngine) begin(ctx context.Context) (txn, error) {
	tx, err := e.writer.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	return &liteTx{liteStatements: liteStatements{tx, tx}, tx: tx, path: e.path, held: map[Lock]func(){}}, nil
}

type liteTx struct {
	liteStatements
	tx    *sql.Tx
	path  string
	held  map[Lock]func() // released when the transaction ends
	depth int             // 0 is the transaction, more is a savepoint
	done  bool
}

func (t *liteTx) begin(ctx context.Context) (txn, error) {
	sp := &liteTx{liteStatements: t.liteStatements, tx: t.tx, path: t.path, held: t.held, depth: t.depth + 1}
	if _, err := t.tx.ExecContext(ctx, "SAVEPOINT "+sp.name()); err != nil {
		return nil, err
	}
	return sp, nil
}

func (t *liteTx) name() string { return "sp" + strconv.Itoa(t.depth) }

func (t *liteTx) commit(ctx context.Context) error {
	if t.depth > 0 {
		_, err := t.tx.ExecContext(ctx, "RELEASE "+t.name())
		t.done = err == nil
		return err
	}
	err := t.tx.Commit()
	t.end()
	return err
}

func (t *liteTx) rollback(ctx context.Context) {
	if t.done {
		return
	}
	if t.depth > 0 {
		_, _ = t.tx.ExecContext(ctx, "ROLLBACK TO "+t.name()+"; RELEASE "+t.name())
		t.done = true
		return
	}
	_ = t.tx.Rollback()
	t.end()
}

func (t *liteTx) end() {
	t.done = true
	for l, unlock := range t.held {
		unlock()
		delete(t.held, l)
	}
}

func (t *liteTx) lock(ctx context.Context, l Lock) error {
	if t.held[l] != nil {
		return nil
	}
	unlock, err := liteLock(ctx, t.path, l)
	if err == nil {
		t.held[l] = unlock
	}
	return err
}

func (t *liteTx) tryLock(_ context.Context, l Lock) (bool, error) {
	if t.held[l] != nil {
		return true, nil
	}
	unlock, ok := liteTryLock(t.path, l)
	if ok {
		t.held[l] = unlock
	}
	return ok, nil
}

func (e liteEngine) lock(ctx context.Context, l Lock) (func(), error) {
	return liteLock(ctx, e.path, l)
}

func (e liteEngine) tryLock(_ context.Context, l Lock) (func(), bool, error) {
	unlock, ok := liteTryLock(e.path, l)
	return unlock, ok, nil
}

// liteLocks holds one channel per file and lock; a value in the channel means it is taken.
var liteLocks sync.Map

func liteLockOf(path string, l Lock) chan struct{} {
	c, _ := liteLocks.LoadOrStore(fmt.Sprintf("%d %s", l, path), make(chan struct{}, 1))
	return c.(chan struct{})
}

func liteLock(ctx context.Context, path string, l Lock) (func(), error) {
	c := liteLockOf(path, l)
	select {
	case c <- struct{}{}:
		return sync.OnceFunc(func() { <-c }), nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func liteTryLock(path string, l Lock) (func(), bool) {
	c := liteLockOf(path, l)
	select {
	case c <- struct{}{}:
		return sync.OnceFunc(func() { <-c }), true
	default:
		return nil, false
	}
}

// SQLite's extended result codes (https://sqlite.org/rescode.html).
const (
	liteConstraintForeignKey = 787
	liteConstraintPrimaryKey = 1555
	liteConstraintTrigger    = 1811 // also ON DELETE RESTRICT
	liteConstraintUnique     = 2067
)

func liteCode(err error) int {
	var e *sqlite.Error
	if errors.As(err, &e) {
		return e.Code()
	}
	return 0
}

func sqliteUnique(err error) bool {
	c := liteCode(err)
	return c == liteConstraintUnique || c == liteConstraintPrimaryKey
}

func sqliteForeignKey(err error) bool {
	c := liteCode(err)
	return c == liteConstraintForeignKey || c == liteConstraintTrigger
}
