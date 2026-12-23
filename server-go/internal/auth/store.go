package auth

import (
	"context"
	"encoding/json"
	"errors"
	"sync"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/betty1116/moneyrill/server-go/internal/passphrase"
)

// Store is where the passphrase record and the sessions live. Same tables as server/auth/store.ts:
// settings.auth_passphrase and sessions(token_hash, expires_at).
type Store interface {
	GetPassphrase(ctx context.Context) (*passphrase.Record, error)
	// SetPassphrase replaces the passphrase and signs every device out.
	SetPassphrase(ctx context.Context, rec passphrase.Record) error
	// CreatePassphrase is first-run setup: it stores the passphrase only if none exists (false when one was there).
	CreatePassphrase(ctx context.Context, rec passphrase.Record) (bool, error)
	CreateSession(ctx context.Context, tokenHash string, expiresAt time.Time) error
	HasSession(ctx context.Context, tokenHash string) (bool, error)
	DeleteSession(ctx context.Context, tokenHash string) error
}

// PgStore is the database store.
type PgStore struct{ Pool *pgxpool.Pool }

func (s PgStore) GetPassphrase(ctx context.Context) (*passphrase.Record, error) {
	var raw []byte
	err := s.Pool.QueryRow(ctx, "SELECT value FROM settings WHERE key='auth_passphrase'").Scan(&raw)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var rec passphrase.Record
	if err := json.Unmarshal(raw, &rec); err != nil {
		return nil, err
	}
	return &rec, nil
}

func (s PgStore) SetPassphrase(ctx context.Context, rec passphrase.Record) error {
	b, _ := json.Marshal(rec)
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	if _, err := tx.Exec(ctx, `INSERT INTO settings(key,value) VALUES('auth_passphrase',$1::jsonb)
		ON CONFLICT(key) DO UPDATE SET value=excluded.value`, string(b)); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, "DELETE FROM sessions"); err != nil { // every device is signed out
		return err
	}
	return tx.Commit(ctx)
}

func (s PgStore) CreatePassphrase(ctx context.Context, rec passphrase.Record) (bool, error) {
	b, _ := json.Marshal(rec)
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return false, err
	}
	defer tx.Rollback(ctx) //nolint:errcheck
	// The insert is the gate: of two racing setups only one adds the row.
	tag, err := tx.Exec(ctx, "INSERT INTO settings(key,value) VALUES('auth_passphrase',$1::jsonb) ON CONFLICT(key) DO NOTHING", string(b))
	if err != nil {
		return false, err
	}
	if tag.RowsAffected() != 1 {
		return false, nil
	}
	if _, err := tx.Exec(ctx, "DELETE FROM sessions"); err != nil {
		return false, err
	}
	return true, tx.Commit(ctx)
}

func (s PgStore) CreateSession(ctx context.Context, tokenHash string, expiresAt time.Time) error {
	if _, err := s.Pool.Exec(ctx, "DELETE FROM sessions WHERE expires_at < now()"); err != nil {
		return err
	}
	_, err := s.Pool.Exec(ctx, "INSERT INTO sessions(token_hash, expires_at) VALUES($1,$2)", tokenHash, expiresAt)
	return err
}

func (s PgStore) HasSession(ctx context.Context, tokenHash string) (bool, error) {
	var ok bool
	err := s.Pool.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM sessions WHERE token_hash=$1 AND expires_at > now())", tokenHash).Scan(&ok)
	return ok, err
}

func (s PgStore) DeleteSession(ctx context.Context, tokenHash string) error {
	_, err := s.Pool.Exec(ctx, "DELETE FROM sessions WHERE token_hash=$1", tokenHash)
	return err
}

// MemoryStore is for tests.
type MemoryStore struct {
	mu       sync.Mutex
	pass     *passphrase.Record
	sessions map[string]time.Time
}

func NewMemoryStore() *MemoryStore { return &MemoryStore{sessions: map[string]time.Time{}} }

func (m *MemoryStore) GetPassphrase(context.Context) (*passphrase.Record, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.pass, nil
}
func (m *MemoryStore) SetPassphrase(_ context.Context, rec passphrase.Record) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.pass = &rec
	m.sessions = map[string]time.Time{}
	return nil
}
func (m *MemoryStore) CreatePassphrase(_ context.Context, rec passphrase.Record) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.pass != nil {
		return false, nil
	}
	m.pass = &rec
	m.sessions = map[string]time.Time{}
	return true, nil
}
func (m *MemoryStore) CreateSession(_ context.Context, h string, exp time.Time) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.sessions[h] = exp
	return nil
}
func (m *MemoryStore) HasSession(_ context.Context, h string) (bool, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	exp, ok := m.sessions[h]
	return ok && exp.After(time.Now()), nil
}
func (m *MemoryStore) DeleteSession(_ context.Context, h string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.sessions, h)
	return nil
}
