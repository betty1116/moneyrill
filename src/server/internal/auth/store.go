package auth

import (
	"context"
	"encoding/json"
	"errors"
	"sync"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/passphrase"
)

// Store is where the passphrase record and the sessions live. Tables:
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

// DBStore is the database store.
type DBStore struct{ DB *db.DB }

func (s DBStore) GetPassphrase(ctx context.Context) (*passphrase.Record, error) {
	var raw []byte
	err := s.DB.QueryRow(ctx, "SELECT value FROM settings WHERE key='auth_passphrase'").Scan(&raw)
	if errors.Is(err, db.ErrNoRows) {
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

func (s DBStore) SetPassphrase(ctx context.Context, rec passphrase.Record) error {
	b, _ := json.Marshal(rec)
	return s.DB.Tx(ctx, func(tx *db.Tx) error {
		if _, err := tx.Exec(ctx, `INSERT INTO settings(key,value) VALUES('auth_passphrase',$1)
		ON CONFLICT(key) DO UPDATE SET value=excluded.value`, string(b)); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, "DELETE FROM sessions") // every device is signed out
		return err
	})
}

func (s DBStore) CreatePassphrase(ctx context.Context, rec passphrase.Record) (bool, error) {
	b, _ := json.Marshal(rec)
	created := false
	err := s.DB.Tx(ctx, func(tx *db.Tx) error {
		// The insert is the gate: of two racing setups only one adds the row.
		n, err := tx.Exec(ctx, "INSERT INTO settings(key,value) VALUES('auth_passphrase',$1) ON CONFLICT(key) DO NOTHING", string(b))
		if err != nil || n != 1 {
			return err
		}
		created = true
		_, err = tx.Exec(ctx, "DELETE FROM sessions")
		return err
	})
	return created && err == nil, err
}

func (s DBStore) CreateSession(ctx context.Context, tokenHash string, expiresAt time.Time) error {
	if _, err := s.DB.Exec(ctx, "DELETE FROM sessions WHERE expires_at < now()"); err != nil {
		return err
	}
	_, err := s.DB.Exec(ctx, "INSERT INTO sessions(token_hash, expires_at) VALUES($1,$2)", tokenHash, expiresAt)
	return err
}

func (s DBStore) HasSession(ctx context.Context, tokenHash string) (bool, error) {
	var ok bool
	err := s.DB.QueryRow(ctx, "SELECT EXISTS(SELECT 1 FROM sessions WHERE token_hash=$1 AND expires_at > now())", tokenHash).Scan(&ok)
	return ok, err
}

func (s DBStore) DeleteSession(ctx context.Context, tokenHash string) error {
	_, err := s.DB.Exec(ctx, "DELETE FROM sessions WHERE token_hash=$1", tokenHash)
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

// Forget deletes the passphrase and every session, for an owner who forgot it: the sign-in page then offers to create one.
func (s DBStore) Forget(ctx context.Context) error {
	return s.DB.Tx(ctx, func(tx *db.Tx) error {
		if _, err := tx.Exec(ctx, "DELETE FROM settings WHERE key='auth_passphrase'"); err != nil {
			return err
		}
		_, err := tx.Exec(ctx, "DELETE FROM sessions")
		return err
	})
}
