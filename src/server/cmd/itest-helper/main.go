//go:build itest

// Command itest-helper runs one internal sync step on the disposable database of tests/integration.ts:
//
//	DATABASE_URL=... itest-helper STEP < input.json     (the answer is the last line on stdout, after any log lines)
//
// Built only with -tags itest (scripts/integration.sh). It refuses a production configuration or database.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"

	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/syncer"
)

func run() (any, error) {
	if len(os.Args) != 2 {
		return nil, errors.New("usage: itest-helper STEP")
	}
	cfg, err := config.Load(os.Getenv)
	if err != nil {
		return nil, err
	}
	ctx := context.Background()
	database, err := db.Open(ctx, cfg.DatabaseURL)
	if err != nil {
		return nil, errors.New("DATABASE_URL is not valid")
	}
	defer database.Close()
	var raw []byte
	var environment string
	if err := database.QueryRow(ctx, `SELECT value FROM settings WHERE key='environment'`).Scan(&raw); err != nil {
		return nil, err
	}
	_ = json.Unmarshal(raw, &environment)
	if cfg.Production || environment != "sandbox" {
		return nil, errors.New("integration steps must never run on production")
	}
	input, err := io.ReadAll(os.Stdin)
	if err != nil {
		return nil, err
	}
	s := syncer.New(database, cfg)
	if u := os.Getenv("YAHOO_URL"); u != "" {
		s.YahooURL = u
	}
	return s.RunTestStep(ctx, os.Args[1], input)
}

func main() {
	out, err := run()
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	_ = json.NewEncoder(os.Stdout).Encode(out)
}
