package backup

import (
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
)

// Config says where backups go and how to make them. Key is the 64-hex-character key (openssl rand -hex 32), kept
// in the Keychain by the Mac app: without it a backup cannot be read, and the key is not in the backup.
type Config struct {
	Dir         string // backups/encrypted-like folder, 0700
	Env         string // "staging" or "production": the file name prefix scripts/backup.sh uses
	Key         string
	DatabaseURL string
	DB          *db.DB // the running server's own SQLite database: a second writer beside it could wait in vain. nil opens DatabaseURL
	PGBin       string // folder with pg_dump and pg_restore; not needed for SQLite
	Keep        int    // newest N kept (14)
	Keys        *Keys  // locked with Key and put in the database before each backup; nil to leave it out
}

// Info is one backup file.
type Info struct {
	Name string    `json:"name"`
	Size int64     `json:"size"`
	Time time.Time `json:"time"`
}

// Manager runs backups one at a time and remembers how the last one went.
type Manager struct {
	Cfg     Config
	mu      sync.Mutex
	running bool
	lastErr string
}

func New(c Config) *Manager {
	if c.Keep < 1 {
		c.Keep = 14
	}
	return &Manager{Cfg: c}
}

func (m *Manager) name(now time.Time) string {
	return fmt.Sprintf("%s-%s%s", m.Cfg.Env, now.Format("20060102-150405"), m.suffix())
}

// suffix tells the backups of a SQLite database from the ones of PostgreSQL, which an installation keeps after it moved.
func (m *Manager) suffix() string {
	if _, ok := db.SQLitePath(m.Cfg.DatabaseURL); ok {
		return ".db.enc"
	}
	return ".dump.enc"
}

// List is the backups for this environment and kind of database, newest first. Others are never counted or removed.
func (m *Manager) List() []Info {
	entries, _ := os.ReadDir(m.Cfg.Dir)
	var out []Info
	for _, e := range entries {
		n := e.Name()
		if e.IsDir() || !strings.HasPrefix(n, m.Cfg.Env+"-") || !strings.HasSuffix(n, m.suffix()) {
			continue
		}
		if fi, err := e.Info(); err == nil {
			out = append(out, Info{n, fi.Size(), fi.ModTime()})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name > out[j].Name })
	return out
}

// LastError is why the last backup failed, "" if it did not.
func (m *Manager) LastError() string {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.lastErr
}

var ErrBusy = errors.New("a backup is already running")

// Run makes one backup: a copy of the database, encrypted, then read back to check it, then the oldest are removed.
func (m *Manager) Run(ctx context.Context) (Info, error) {
	m.mu.Lock()
	if m.running {
		m.mu.Unlock()
		return Info{}, ErrBusy
	}
	m.running = true
	m.mu.Unlock()
	info, err := m.run(ctx)
	m.mu.Lock()
	m.running = false
	if err != nil {
		m.lastErr = err.Error()
	} else {
		m.lastErr = ""
	}
	m.mu.Unlock()
	return info, err
}

// SaveKeys keeps the locked copy of the installation's keys in the database.
func (m *Manager) SaveKeys(ctx context.Context) error {
	if m.Cfg.Keys == nil {
		return nil
	}
	if m.Cfg.DB != nil {
		return SaveKeyCopy(ctx, m.Cfg.DB, m.Cfg.Key, *m.Cfg.Keys)
	}
	return SaveKeyCopyTo(ctx, m.Cfg.DatabaseURL, m.Cfg.Key, *m.Cfg.Keys)
}

func (m *Manager) run(ctx context.Context) (Info, error) {
	c := m.Cfg
	if err := os.MkdirAll(c.Dir, 0o700); err != nil {
		return Info{}, err
	}
	if err := m.SaveKeys(ctx); err != nil { // the data still deserves its backup
		applog.Warn("backup.no_key_copy", applog.Fields{"message": err.Error()})
	}
	final := filepath.Join(c.Dir, m.name(time.Now()))
	tmp := filepath.Join(c.Dir, "."+filepath.Base(final)+".tmp")
	defer os.Remove(tmp)
	if old, err := filepath.Glob(filepath.Join(c.Dir, "."+c.Env+"-*"+m.suffix()+".tmp")); err == nil {
		for _, f := range old { // of a backup that was cut off; only one runs at a time
			_ = os.Remove(f)
		}
	}

	out, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o600)
	if err != nil {
		return Info{}, err
	}
	enc, err := NewEncryptWriter(out, c.Key)
	if err != nil {
		out.Close()
		return Info{}, err
	}
	sum := sha256.New()
	path, lite := db.SQLitePath(c.DatabaseURL)
	var derr error
	if lite {
		derr = snapshot(ctx, c.DB, path, io.MultiWriter(enc, sum))
	} else {
		derr = c.pgDump(ctx, enc)
	}
	cerr := enc.Close()
	serr := out.Sync()
	out.Close()
	if derr != nil {
		return Info{}, derr
	}
	if cerr != nil || serr != nil {
		return Info{}, fmt.Errorf("could not write the backup: %v %v", cerr, serr)
	}
	if lite {
		err = sameContent(tmp, c.Key, sum.Sum(nil))
	} else {
		err = m.verify(ctx, tmp)
	}
	if err != nil {
		return Info{}, fmt.Errorf("the backup did not verify and was discarded: %w", err)
	}
	if err := os.Rename(tmp, final); err != nil {
		return Info{}, err
	}
	if err := db.SyncDir(c.Dir); err != nil {
		return Info{}, err
	}
	m.rotate()
	fi, _ := os.Stat(final)
	applog.Info("backup.done", applog.Fields{"file": filepath.Base(final), "bytes": fi.Size()})
	return Info{filepath.Base(final), fi.Size(), fi.ModTime()}, nil
}

func (c Config) pgDump(ctx context.Context, out io.Writer) error {
	dump := exec.CommandContext(ctx, filepath.Join(c.PGBin, "pg_dump"), "-Fc", "-d", c.DatabaseURL)
	dump.Stdout = out
	var stderr bytes.Buffer
	dump.Stderr = &stderr
	if err := dump.Run(); err != nil {
		return fmt.Errorf("pg_dump failed: %v: %s", err, tail(stderr.String()))
	}
	return nil
}

// verify decrypts the file into `pg_restore -l`: it must be readable, and a PostgreSQL archive.
func (m *Manager) verify(ctx context.Context, file string) error {
	f, err := os.Open(file)
	if err != nil {
		return err
	}
	defer f.Close()
	list := exec.CommandContext(ctx, filepath.Join(m.Cfg.PGBin, "pg_restore"), "-l")
	in, err := list.StdinPipe()
	if err != nil {
		return err
	}
	var stderr bytes.Buffer
	list.Stdout = io.Discard
	list.Stderr = &stderr
	if err := list.Start(); err != nil {
		return err
	}
	// pg_restore -l stops reading once it has the table of contents; decrypting goes on to the end regardless, so the
	// whole file is shown to decrypt (the padding of the last block checks the key).
	derr := decryptAs(&drainAfterClose{w: in}, f, m.Cfg.Key, postgresBackup)
	in.Close()
	lerr := list.Wait()
	if derr != nil {
		return derr
	}
	if lerr != nil {
		return fmt.Errorf("pg_restore cannot read it: %s", tail(stderr.String()))
	}
	return nil
}

func (m *Manager) rotate() {
	all := m.List()
	for i := m.Cfg.Keep; i < len(all); i++ {
		_ = os.Remove(filepath.Join(m.Cfg.Dir, all[i].Name))
	}
}

func tail(s string) string {
	s = strings.TrimSpace(s)
	if len(s) > 300 {
		return s[len(s)-300:]
	}
	return s
}

// BeforeMigrations makes a backup when d, the database as an earlier version left it, has migrations to come. The server
// must not go on when it fails: a migration cannot be undone.
func (m *Manager) BeforeMigrations(ctx context.Context, d *db.DB) error {
	pending, err := migrate.Pending(ctx, d)
	if err != nil || len(pending) == 0 {
		return err
	}
	info, err := m.Run(ctx)
	if err != nil {
		return fmt.Errorf("no backup could be made before updating the database, so it was not changed: %w", err)
	}
	applog.Info("backup.before_migrations", applog.Fields{"file": info.Name, "migrations": len(pending)})
	return nil
}

// Due says whether the newest backup is older than `every` (or there is none).
func (m *Manager) Due(now time.Time, every time.Duration) bool {
	l := m.List()
	return len(l) == 0 || now.Sub(l[0].Time) >= every
}

// RunDaily keeps a backup no older than a day: it checks at start and every ten minutes, so a Mac that slept through
// the usual time, or an app that was closed, catches up as soon as it is running again.
func (m *Manager) RunDaily(ctx context.Context) {
	check := func() {
		if !m.Due(time.Now(), 24*time.Hour) {
			return
		}
		if _, err := m.Run(ctx); err != nil && !errors.Is(err, ErrBusy) && ctx.Err() == nil {
			applog.Error("backup.failed", applog.Fields{"message": err.Error()})
		}
	}
	check()
	t := time.NewTicker(10 * time.Minute)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
			check()
		}
	}
}

// drainAfterClose passes writes on until the reader goes away, then accepts and drops the rest.
type drainAfterClose struct {
	w      io.Writer
	closed bool
}

func (d *drainAfterClose) Write(p []byte) (int, error) {
	if d.closed {
		return len(p), nil
	}
	if _, err := d.w.Write(p); err != nil {
		d.closed = true
	}
	return len(p), nil
}
