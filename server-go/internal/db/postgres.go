package db

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

// ErrNoRows is what Row.Scan returns when the query found nothing, with either engine.
var ErrNoRows = pgx.ErrNoRows

// pgDriver is what a pool and a transaction of the driver share.
type pgDriver interface {
	Exec(ctx context.Context, sql string, args ...any) (pgconn.CommandTag, error)
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

type pgStatements struct{ d pgDriver }

func (pgStatements) sqlite() bool { return false }

func (c pgStatements) exec(ctx context.Context, sql string, args []any) (int64, error) {
	tag, err := c.d.Exec(ctx, sql, args...)
	return tag.RowsAffected(), err
}

func (c pgStatements) query(ctx context.Context, sql string, args []any) (Rows, error) {
	rows, err := c.d.Query(ctx, sql, args...)
	if err != nil {
		return nil, err // not a nil driver value in a non-nil interface
	}
	return rows, nil
}

func (c pgStatements) queryRow(ctx context.Context, sql string, args []any) Row {
	return c.d.QueryRow(ctx, sql, args...)
}

type pgEngine struct {
	pgStatements
	pool *pgxpool.Pool
}

func openPostgres(ctx context.Context, url string) (engine, error) {
	cfg, err := pgxpool.ParseConfig(url)
	if err != nil {
		return nil, err
	}
	// Text-format results and client-side parameters: numeric and dates come back exactly as PostgreSQL prints them.
	cfg.ConnConfig.DefaultQueryExecMode = pgx.QueryExecModeSimpleProtocol
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		return nil, err
	}
	return pgEngine{pgStatements{pool}, pool}, nil
}

func (e pgEngine) close() { e.pool.Close() }

func (e pgEngine) begin(ctx context.Context) (txn, error) { return pgBegin(ctx, e.pool) }

type pgTx struct {
	pgStatements
	tx pgx.Tx
}

func pgBegin(ctx context.Context, d interface {
	Begin(ctx context.Context) (pgx.Tx, error)
}) (txn, error) {
	tx, err := d.Begin(ctx)
	if err != nil {
		return nil, err
	}
	return pgTx{pgStatements{tx}, tx}, nil
}

func (t pgTx) begin(ctx context.Context) (txn, error) { return pgBegin(ctx, t.tx) } // a savepoint
func (t pgTx) commit(ctx context.Context) error       { return t.tx.Commit(ctx) }
func (t pgTx) rollback(ctx context.Context)           { _ = t.tx.Rollback(ctx) }

func (t pgTx) lock(ctx context.Context, l Lock) error {
	_, err := t.tx.Exec(ctx, "SELECT pg_advisory_xact_lock($1)", int64(l))
	return err
}

func (t pgTx) tryLock(ctx context.Context, l Lock) (ok bool, err error) {
	err = t.tx.QueryRow(ctx, "SELECT pg_try_advisory_xact_lock($1)", int64(l)).Scan(&ok)
	return ok, err
}

func (e pgEngine) lock(ctx context.Context, l Lock) (unlock func(), err error) {
	c, err := e.pool.Acquire(ctx)
	if err != nil {
		return nil, err
	}
	if _, err := c.Exec(ctx, "SELECT pg_advisory_lock($1)", int64(l)); err != nil {
		c.Release()
		return nil, err
	}
	return pgUnlocker(ctx, c, l), nil
}

func (e pgEngine) tryLock(ctx context.Context, l Lock) (unlock func(), ok bool, err error) {
	c, err := e.pool.Acquire(ctx)
	if err != nil {
		return nil, false, err
	}
	if err := c.QueryRow(ctx, "SELECT pg_try_advisory_lock($1)", int64(l)).Scan(&ok); err != nil || !ok {
		c.Release()
		return nil, false, err
	}
	return pgUnlocker(ctx, c, l), true, nil
}

func pgUnlocker(ctx context.Context, c *pgxpool.Conn, l Lock) func() {
	return func() {
		_, _ = c.Exec(context.WithoutCancel(ctx), "SELECT pg_advisory_unlock($1)", int64(l))
		c.Release()
	}
}

func postgresCode(err error) string {
	var pe *pgconn.PgError
	if errors.As(err, &pe) {
		return pe.Code
	}
	return ""
}
