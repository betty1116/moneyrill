// Command moneyrill-server is the Go server for Moneyrill. First slice: configuration, migrations and /api/health.
package main

import (
	"context"
	"errors"
	"fmt"
	"io/fs"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	moneyrill "github.com/betty1116/moneyrill"
	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/auth"
	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/httpapi"
	"github.com/betty1116/moneyrill/server-go/internal/migrate"
	"github.com/betty1116/moneyrill/server-go/internal/seed"
	"github.com/betty1116/moneyrill/server-go/internal/syncer"
	"github.com/betty1116/moneyrill/server-go/internal/tailnet"
	"github.com/betty1116/moneyrill/server-go/internal/tokencrypto"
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
	cfg, err := config.Load(os.Getenv)
	if err != nil {
		fatal("config.invalid", err)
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
	poolCfg, err := pgxpool.ParseConfig(cfg.DatabaseURL)
	if err != nil {
		fmt.Fprintln(os.Stderr, "DATABASE_URL:", err)
		os.Exit(1)
	}
	// Text-format results and client-side parameters: numeric and dates come back exactly as Postgres prints them.
	poolCfg.ConnConfig.DefaultQueryExecMode = pgx.QueryExecModeSimpleProtocol
	pool, err := pgxpool.NewWithConfig(ctx, poolCfg)
	if err != nil {
		fatal("db.connect", err)
	}
	defer pool.Close()
	if err := migrate.Run(ctx, pool, moneyrill.Migrations, "server/db/migrations", cfg.PlaidEnv, cfg.Production); err != nil {
		fatal("db.migrate", err)
	}
	// "worker" runs only the schedule (the Docker worker service); RUN_WORKER=true runs it inside the server (the Mac app).
	if len(os.Args) > 1 && os.Args[1] == "worker" {
		syncer.New(pool, cfg).RunScheduler(ctx)
		return
	}
	// Staging's made-up demo data (never in production), once; SEED_DEMO=false leaves a staging database empty (the Mac app).
	if !cfg.Production && os.Getenv("SEED_DEMO") != "false" {
		if err := seed.Run(ctx, pool, time.Now()); err != nil {
			fatal("db.seed", err)
		}
	}
	if os.Getenv("RUN_WORKER") == "true" {
		go syncer.New(pool, cfg).RunScheduler(ctx)
	}
	app := httpapi.LogRequests(httpapi.New(cfg, httpapi.Deps{Auth: auth.New(auth.PgStore{Pool: pool}, 400*time.Millisecond), DB: pool, UI: webUI(cfg)}))
	handler := app
	// The Mac app signs the Mac in to Tailscale from inside the server (tsnet). Its control routes exist only on this
	// loopback listener, behind the token the app made for this launch; the tailnet gets just `app`.
	if token, dir := os.Getenv("CONTROL_TOKEN"), os.Getenv("TAILNET_DIR"); token != "" && dir != "" {
		tn := tailnet.New(dir, app, config.SetTailnetName)
		mux := http.NewServeMux()
		mux.Handle("/control/", tailnet.Control(tn, token))
		mux.Handle("/", app)
		handler = mux
		go func() { <-ctx.Done(); tn.Disconnect() }()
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
