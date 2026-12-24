// Command moneyrill-server is the Go server for Moneyrill. First slice: configuration, migrations and /api/health.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"strings"
	"syscall"
	"time"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/auth"
	"github.com/betty1116/moneyrill/src/server/internal/backup"
	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/httpapi"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
	"github.com/betty1116/moneyrill/src/server/internal/rehearsal"
	"github.com/betty1116/moneyrill/src/server/internal/seed"
	"github.com/betty1116/moneyrill/src/server/internal/syncer"
	"github.com/betty1116/moneyrill/src/server/internal/tailnet"
	"github.com/betty1116/moneyrill/src/server/internal/tokencrypto"
)

func fatal(event string, err error) {
	applog.Error(event, applog.Fields{"message": err.Error()})
	os.Exit(1)
}

// healthcheck is for the container's HEALTHCHECK (the image has no shell or curl): exit 0 when /api/health answers.
func healthcheck() int {
	port := os.Getenv("PORT")
	if port == "" {
		port = "3002"
	}
	c := http.Client{Timeout: 3 * time.Second}
	res, err := c.Get(fmt.Sprintf("http://127.0.0.1:%s/api/health", port))
	if err != nil || res.StatusCode != http.StatusOK {
		return 1
	}
	return 0
}

// webUI finds the built UI: UI_DIR, else ./dist next to where it runs, else the copy compiled in (-tags embedui).
func webUI(cfg *config.Config) fs.FS {
	dir := cfg.UIDir
	if dir == "" {
		if st, err := os.Stat("dist"); err == nil && st.IsDir() {
			dir = "dist"
		}
	}
	if dir != "" {
		return os.DirFS(dir)
	}
	if moneyrill.HasEmbeddedUI {
		sub, err := fs.Sub(moneyrill.UI, "dist")
		if err == nil {
			return sub
		}
	}
	return nil
}

func main() {
	if len(os.Args) > 1 && os.Args[1] == "healthcheck" {
		os.Exit(healthcheck())
	}
	// moneyrill-server decrypt-backup FILE: the plain dump on stdout (BACKUP_KEY in the environment), for
	//   BACKUP_KEY=... moneyrill-server decrypt-backup staging-....dump.enc | pg_restore -d DATABASE
	// The same works for a backup that scripts/backup.sh made. For a .db.enc it is the database file itself: > moneyrill.db
	if len(os.Args) > 2 && os.Args[1] == "decrypt-backup" {
		os.Exit(decryptBackup(os.Args[2]))
	}
	// moneyrill-server check-backup FILE.db.enc: proves that it restores, and prints what is in it (counts only).
	if len(os.Args) > 2 && os.Args[1] == "check-backup" {
		os.Exit(checkBackup(os.Args[2]))
	}
	// For scripts/ and docker compose, on the SQLite database of DATABASE_URL (database.go):
	//   make-backup < backup.key > FILE.db.enc    an encrypted backup, also while the server runs
	//   check-database                            what is in it, as JSON (counts only); fails when there is none
	//   forget-passphrase                         deletes the sign-in passphrase and every session: the next visitor sets one
	//   set-aside-database                        renames it, with the server stopped; nothing is deleted
	if len(os.Args) == 2 {
		switch os.Args[1] {
		case "make-backup":
			os.Exit(makeBackup())
		case "check-database":
			os.Exit(checkDatabase())
		case "forget-passphrase":
			os.Exit(forgetPassphrase())
		case "set-aside-database":
			os.Exit(setAsideDatabase())
		}
	}
	// moneyrill-server export-sqlite FILE.db: DATABASE_URL (PostgreSQL, a restored backup; only read) into a new SQLite file.
	// With --same-keys the bank tokens are copied without TOKEN_KEY to check them (src/app/scripts/convert-data.sh).
	if len(os.Args) > 2 && os.Args[1] == "export-sqlite" {
		os.Exit(exportSQLite(os.Args[2], len(os.Args) > 3 && os.Args[3] == "--same-keys"))
	}
	// moneyrill-server import-backup FILE: moves an installation into this empty one (the Mac app runs it with the
	// server stopped; docker compose run does in Docker). FILE can be - for stdin, here and for check-backup and
	// rehearsal-check. BACKUP_KEY, IMPORT_TOKEN_KEY (else KEY_FILE; neither for a backup of the Mac app), DATABASE_URL, PG_BIN and PLAID_ENV in the environment; prints a JSON summary.
	if len(os.Args) > 2 && os.Args[1] == "import-backup" {
		os.Exit(importBackup(os.Args[2]))
	}
	// moneyrill-server keys-status, keys-recover: the Mac app asks these, before it starts the server, when its keys are
	// missing from the Keychain. DATABASE_URL and (recover) RECOVERY_KEY in the environment; the answer is JSON.
	if len(os.Args) > 1 && (os.Args[1] == "keys-status" || os.Args[1] == "keys-recover") {
		os.Exit(keys(os.Args[1]))
	}
	cfg, err := config.Load(os.Getenv)
	if err != nil {
		fatal("config.invalid", err)
	}
	// "rehearsal-check FILE.db.enc": the release dress rehearsal on the database in a backup (BACKUP_KEY).
	if len(os.Args) > 2 && os.Args[1] == "rehearsal-check" {
		os.Exit(rehearseBackup(context.Background(), cfg, os.Args[2]))
	}
	// Say it at start-up, not at the first sync; the app still runs (manual accounts and reports need no key).
	if _, err := tokencrypto.Load(cfg.TokenKey, cfg.KeyFile); err != nil {
		applog.Error("config.token_key", applog.Fields{"problem": err.Error()})
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	// The Mac app sets PARENT_PID: if the app is gone (crashed or killed) the server must not keep running on its own.
	if want := os.Getenv("PARENT_PID"); want != "" {
		go func() {
			for range time.Tick(2 * time.Second) {
				if strconv.Itoa(os.Getppid()) != want {
					applog.Info("server.parent_gone", applog.Fields{})
					stop()
					return
				}
			}
		}()
	}
	if cfg.DatabaseURL == "" {
		fatal("config.invalid", errors.New("DATABASE_URL is required"))
	}
	database, err := db.Open(ctx, cfg.DatabaseURL)
	if err != nil {
		fmt.Fprintln(os.Stderr, "DATABASE_URL:", err)
		os.Exit(1)
	}
	defer database.Close()
	// "rehearsal-check" alone: the same on the database of DATABASE_URL, which must be a throwaway copy.
	// It runs the migrations itself, so it comes before them here.
	if len(os.Args) > 1 && os.Args[1] == "rehearsal-check" {
		res := rehearsal.Check(ctx, database, cfg)
		_ = json.NewEncoder(os.Stdout).Encode(res)
		if res.Result != "PASS" {
			os.Exit(1)
		}
		return
	}
	// Encrypted backups, daily and before a migration, when the Mac app gives a folder and a key, and for PostgreSQL its tools (Docker uses scripts/backup.sh).
	var backups *backup.Manager
	_, onSQLite := db.SQLitePath(cfg.DatabaseURL)
	if dir, key, bin := os.Getenv("BACKUP_DIR"), os.Getenv("BACKUP_KEY"), os.Getenv("PG_BIN"); dir != "" && key != "" && (bin != "" || onSQLite) {
		if _, err := tokencrypto.ParseKey(key, "BACKUP_KEY"); err != nil {
			fatal("config.invalid", err)
		}
		env := "staging"
		if cfg.Production {
			env = "production"
		}
		backups = backup.New(backup.Config{Dir: dir, Env: env, Key: key, DatabaseURL: cfg.DatabaseURL, PGBin: bin, Keep: 14,
			Keys: &backup.Keys{TokenKey: strings.TrimSpace(cfg.TokenKey), PlaidClientID: cfg.PlaidClientID, PlaidSecret: cfg.PlaidSecret}})
		if onSQLite {
			backups.Cfg.DB = database
		}
		if err := backups.BeforeMigrations(ctx, database); err != nil {
			fatal("backup.before_migrations", err)
		}
	}
	if err := migrate.Run(ctx, database, cfg.PlaidEnv, cfg.Production); err != nil {
		fatal("db.migrate", err)
	}
	// RUN_WORKER=true runs the schedule inside the server (Docker and the Mac app). "worker" runs only the schedule, for
	// PostgreSQL: with SQLite the locks between a sync and the server hold only within one process.
	if len(os.Args) > 1 && os.Args[1] == "worker" {
		if _, lite := db.SQLitePath(cfg.DatabaseURL); lite {
			fatal("config.invalid", errors.New("with SQLite the worker runs inside the server: set RUN_WORKER=true"))
		}
		syncer.New(database, cfg).RunScheduler(ctx)
		return
	}
	// Staging's made-up demo data (never in production), once; SEED_DEMO=false leaves a staging database empty (the Mac app).
	if !cfg.Production && os.Getenv("SEED_DEMO") != "false" {
		if err := seed.Run(ctx, database, time.Now()); err != nil {
			fatal("db.seed", err)
		}
	}
	if _, err := syncer.New(database, cfg).RemapAutoCategories(ctx); err != nil {
		fatal("db.remap", err)
	}
	if os.Getenv("RUN_WORKER") == "true" {
		go syncer.New(database, cfg).RunScheduler(ctx)
	}
	app := httpapi.LogRequests(httpapi.New(cfg, httpapi.Deps{Auth: auth.New(auth.DBStore{DB: database}, 400*time.Millisecond), DB: database, UI: webUI(cfg)}))
	handler := app
	if backups != nil {
		if err := backups.SaveKeys(ctx); err != nil {
			applog.Warn("backup.no_key_copy", applog.Fields{"message": err.Error()})
		}
		if os.Getenv("RUN_WORKER") == "true" {
			go backups.RunDaily(ctx)
		}
	}
	// The Mac app signs the Mac in to Tailscale from inside the server (tsnet). Its control routes exist only on this
	// loopback listener, behind the token the app made for this launch; the tailnet gets just `app`.
	if token, dir := os.Getenv("CONTROL_TOKEN"), os.Getenv("TAILNET_DIR"); token != "" && dir != "" {
		tn := tailnet.New(dir, app, config.SetTailnetName)
		mux := http.NewServeMux()
		mux.Handle("/control/tailscale", tailnet.Control(tn, token))
		mux.Handle("/control/tailscale/", tailnet.Control(tn, token))
		if backups != nil {
			mux.Handle("/control/backups", backup.Control(backups, token))
			mux.Handle("/control/backups/", backup.Control(backups, token))
		}
		mux.Handle("/", app)
		handler = mux
		go func() { <-ctx.Done(); tn.Close() }() // a shutdown keeps the marker: the next start reconnects
		tn.Resume()
	}
	srv := &http.Server{Addr: cfg.ListenAddr(), Handler: handler, ReadHeaderTimeout: 10 * time.Second}
	go func() {
		<-ctx.Done()
		sctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		_ = srv.Shutdown(sctx)
	}()
	applog.Info("server.listening", applog.Fields{"addr": cfg.ListenAddr(), "mode": cfg.PlaidEnv})
	if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
		fatal("server.listen", err)
	}
}

func decryptBackup(path string) int {
	key := strings.TrimSpace(os.Getenv("BACKUP_KEY"))
	if _, err := tokencrypto.ParseKey(key, "BACKUP_KEY"); err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	f, err := os.Open(path)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	defer f.Close()
	if err := backup.DecryptDump(os.Stdout, f, key); err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	return 0
}

func exportSQLite(path string, sameKeys bool) int {
	key := strings.TrimSpace(os.Getenv("TOKEN_KEY"))
	if file := os.Getenv("KEY_FILE"); key == "" && file != "" {
		b, err := os.ReadFile(file)
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			return 1
		}
		key = strings.TrimSpace(string(b))
	}
	sum, err := backup.Export(context.Background(), backup.ExportOptions{DatabaseURL: os.Getenv("DATABASE_URL"), To: path, PlaidEnv: os.Getenv("PLAID_ENV"), TokenKey: key, SameKeys: sameKeys})
	if err != nil {
		fmt.Fprintln(os.Stderr, "Not converted:", err)
		return 1
	}
	_ = json.NewEncoder(os.Stdout).Encode(sum)
	return 0
}

func keys(what string) int {
	ctx, url := context.Background(), os.Getenv("DATABASE_URL")
	var answer any
	var err error
	if what == "keys-status" {
		answer, err = backup.Status(ctx, url)
	} else {
		answer, err = backup.Recover(ctx, url, os.Getenv("RECOVERY_KEY"))
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		return 1
	}
	_ = json.NewEncoder(os.Stdout).Encode(answer)
	return 0
}
