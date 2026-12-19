// Package auth is the single-passphrase sign-in: sessions, lockout, first-run setup and change. Port of
// server/auth/service.ts, with the same messages and status codes, and the same sessions table (a cookie issued by
// the Node server stays valid here, and the other way round).
package auth

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"math"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/betty1116/moneyrill/server-go/internal/passphrase"
)

const (
	Cookie        = "sw_session"
	sessionDays   = 30
	maxFailures   = 5
	lockout       = 15 * time.Minute
	maxTracked    = 1000
	scryptWorkers = 4 // like Node's thread pool: bounds the memory scrypt uses at once
)

// Error carries the HTTP status and the message the API returns.
type Error struct {
	Message string
	Status  int
}

func (e *Error) Error() string { return e.Message }

const noPassphrase = "No passphrase is set yet. Open the app in a browser to create one."

func sha(token string) string {
	s := sha256.Sum256([]byte(token))
	return hex.EncodeToString(s[:])
}

// ReadCookie finds name in a Cookie header ("" when absent).
func ReadCookie(header, name string) string {
	for _, part := range strings.Split(header, ";") {
		i := strings.Index(part, "=")
		if i > 0 && strings.TrimSpace(part[:i]) == name {
			v, err := url.PathUnescape(strings.TrimSpace(part[i+1:]))
			if err != nil {
				return ""
			}
			return v
		}
	}
	return ""
}

// SessionCookie is the Set-Cookie value for a new session.
func SessionCookie(token string, secure bool) string {
	s := fmt.Sprintf("%s=%s; HttpOnly; SameSite=Strict; Path=/; Max-Age=%d", Cookie, token, sessionDays*24*3600)
	if secure {
		s += "; Secure"
	}
	return s
}

// ClearedCookie signs the browser out.
var ClearedCookie = Cookie + "=; HttpOnly; SameSite=Strict; Path=/; Max-Age=0"

type attempt struct {
	failures    int
	lockedUntil time.Time
	seq         uint64
}

type Service struct {
	store Store
	delay time.Duration
	now   func() time.Time
	sem   chan struct{}

	mu       sync.Mutex
	attempts map[string]*attempt // per client address, so one stranger cannot lock the owner out
	seq      uint64
}

// New: failureDelay is the pause after a wrong passphrase (400 ms in the app, 0 in tests).
func New(store Store, failureDelay time.Duration) *Service {
	return &Service{store: store, delay: failureDelay, now: time.Now, sem: make(chan struct{}, scryptWorkers), attempts: map[string]*attempt{}}
}

// Status is what /api/auth/status returns.
type Status struct {
	Configured    bool `json:"configured"`
	Authenticated bool `json:"authenticated"`
}

func (s *Service) Status(ctx context.Context, cookieHeader string) (Status, error) {
	rec, err := s.store.GetPassphrase(ctx)
	if err != nil {
		return Status{}, err
	}
	ok, err := s.IsAuthenticated(ctx, cookieHeader)
	return Status{Configured: rec != nil, Authenticated: ok}, err
}

func (s *Service) IsAuthenticated(ctx context.Context, cookieHeader string) (bool, error) {
	token := ReadCookie(cookieHeader, Cookie)
	if token == "" {
		return false, nil
	}
	return s.store.HasSession(ctx, sha(token))
}

func (s *Service) verify(pass string, rec passphrase.Record) bool {
	s.sem <- struct{}{}
	defer func() { <-s.sem }()
	return passphrase.Verify(pass, rec)
}

func (s *Service) hash(pass *string) (*passphrase.Record, error) {
	if pass == nil {
		return nil, &Error{"Enter a passphrase", 400}
	}
	s.sem <- struct{}{}
	defer func() { <-s.sem }()
	rec, err := passphrase.Hash(*pass)
	if err != nil {
		return nil, &Error{err.Error(), 400}
	}
	return rec, nil
}

// Login checks the passphrase (nil when the body had none or not a string) and returns a new session token.
func (s *Service) Login(ctx context.Context, pass *string, client string) (string, error) {
	rec, err := s.store.GetPassphrase(ctx)
	if err != nil {
		return "", err
	}
	if rec == nil {
		return "", &Error{noPassphrase, 503}
	}
	now := s.now()
	if err := s.checkLock(client, now); err != nil {
		return "", err
	}
	if pass == nil || !s.verify(*pass, *rec) {
		s.fail(client, now)
		return "", &Error{"Incorrect passphrase", 401}
	}
	return s.startSession(ctx, client, now)
}

// Setup is first run: choose the passphrase and sign in. Only while none exists, so it can never replace one.
func (s *Service) Setup(ctx context.Context, pass *string, client string) (string, error) {
	if rec, err := s.store.GetPassphrase(ctx); err != nil {
		return "", err
	} else if rec != nil {
		return "", &Error{"A passphrase is already set", 409}
	}
	rec, err := s.hash(pass)
	if err != nil {
		return "", err
	}
	created, err := s.store.CreatePassphrase(ctx, *rec)
	if err != nil {
		return "", err
	}
	if !created {
		return "", &Error{"A passphrase is already set", 409}
	}
	return s.startSession(ctx, client, s.now())
}

// Change replaces the passphrase from a signed-in browser. A wrong current passphrase counts toward the same
// lockout as sign-in. Every device is signed out; the browser that changed it gets a fresh session.
func (s *Service) Change(ctx context.Context, current, pass *string, cookieHeader, client string) (string, error) {
	rec, err := s.store.GetPassphrase(ctx)
	if err != nil {
		return "", err
	}
	if rec == nil {
		return "", &Error{noPassphrase, 503}
	}
	if ok, err := s.IsAuthenticated(ctx, cookieHeader); err != nil {
		return "", err
	} else if !ok {
		return "", &Error{"Sign in required", 401}
	}
	now := s.now()
	if err := s.checkLock(client, now); err != nil {
		return "", err
	}
	if current == nil || !s.verify(*current, *rec) {
		s.fail(client, now)
		return "", &Error{"Incorrect passphrase", 401}
	}
	next, err := s.hash(pass)
	if err != nil {
		return "", err
	}
	if err := s.store.SetPassphrase(ctx, *next); err != nil {
		return "", err
	}
	return s.startSession(ctx, client, now)
}

func (s *Service) Logout(ctx context.Context, cookieHeader string) error {
	if token := ReadCookie(cookieHeader, Cookie); token != "" {
		return s.store.DeleteSession(ctx, sha(token))
	}
	return nil
}

func (s *Service) checkLock(client string, now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if a := s.attempts[client]; a != nil && now.Before(a.lockedUntil) {
		mins := int(math.Ceil(a.lockedUntil.Sub(now).Minutes()))
		return &Error{fmt.Sprintf("Too many attempts. Try again in %d minutes.", mins), 429}
	}
	return nil
}

func (s *Service) fail(client string, now time.Time) {
	s.mu.Lock()
	a := s.attempts[client]
	if a == nil {
		a = &attempt{}
	}
	if a.failures++; a.failures >= maxFailures {
		a.lockedUntil = now.Add(lockout)
		a.failures = 0
	}
	s.seq++
	a.seq = s.seq
	s.attempts[client] = a
	for len(s.attempts) > maxTracked { // bounded memory: forget the oldest addresses first
		var oldest string
		var min uint64 = math.MaxUint64
		for k, v := range s.attempts {
			if v.seq < min {
				min, oldest = v.seq, k
			}
		}
		delete(s.attempts, oldest)
	}
	s.mu.Unlock()
	time.Sleep(s.delay)
}

func (s *Service) startSession(ctx context.Context, client string, now time.Time) (string, error) {
	s.mu.Lock()
	delete(s.attempts, client)
	s.mu.Unlock()
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	token := base64.RawURLEncoding.EncodeToString(b)
	if err := s.store.CreateSession(ctx, sha(token), now.Add(sessionDays*24*time.Hour)); err != nil {
		return "", err
	}
	return token, nil
}
