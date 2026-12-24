package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/auth"
	"github.com/betty1116/moneyrill/src/server/internal/backup"
	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/rehearsal"
)

// The commands for backups and for the database file. The image has no shell, so scripts/ runs these in a container.

func failed(err error) int {
	fmt.Fprintln(os.Stderr, err)
	return 1
}

func printed(v any) int {
	if err := json.NewEncoder(os.Stdout).Encode(v); err != nil {
		return failed(err)
	}
	return 0
}

// databaseFile is the SQLite file of DATABASE_URL.
func databaseFile() (string, error) {
	path, ok := db.SQLitePath(os.Getenv("DATABASE_URL"))
	if !ok {
		return "", errors.New("DATABASE_URL must be a SQLite file (sqlite:/path)")
	}
	return path, nil
}

// fromStdin is file itself, or for "-" a temporary copy of stdin (still encrypted). Call done when finished with it.
func fromStdin(file string) (path string, done func(), err error) {
	if file != "-" {
		return file, func() {}, nil
	}
	f, err := os.CreateTemp("", "moneyrill-backup-")
	if err != nil {
		return "", nil, err
	}
	done = func() { _ = os.Remove(f.Name()) }
	_, err = io.Copy(f, os.Stdin)
	if err = errors.Join(err, f.Close()); err != nil {
		done()
		return "", nil, err
	}
	return f.Name(), done, nil
}

func makeBackup() int {
	path, err := databaseFile()
	if err != nil {
		return failed(err)
	}
	key, err := io.ReadAll(io.LimitReader(os.Stdin, 1024))
	if err != nil {
		return failed(err)
	}
	if err := backup.Stream(context.Background(), path, strings.TrimSpace(string(key)), os.Stdout); err != nil {
		return failed(err)
	}
	return 0
}

func checkDatabase() int {
	path, err := databaseFile()
	if err != nil {
		return failed(err)
	}
	st, err := backup.CheckDatabase(context.Background(), path)
	if err != nil {
		return failed(err)
	}
	return printed(st)
}

func forgetPassphrase() int {
	path, err := databaseFile()
	if err != nil {
		return failed(err)
	}
	if _, err := os.Stat(path); err != nil { // opening it would make an empty one
		return failed(err)
	}
	d, err := db.Open(context.Background(), "sqlite:"+path)
	if err != nil {
		return failed(err)
	}
	defer d.Close()
	if err := (auth.DBStore{DB: d}).Forget(context.Background()); err != nil {
		return failed(err)
	}
	fmt.Println("The passphrase and all sessions are deleted. Open the app now and create a new one.")
	return 0
}

func setAsideDatabase() int {
	path, err := databaseFile()
	if err != nil {
		return failed(err)
	}
	ext := filepath.Ext(path)
	to := strings.TrimSuffix(path, ext) + "-" + time.Now().UTC().Format("20060102-150405") + ext
	if err := db.SetAside(context.Background(), path, to); err != nil {
		return failed(err)
	}
	fmt.Println(to)
	return 0
}

func checkBackup(file string) int {
	path, done, err := fromStdin(file)
	if err != nil {
		return failed(err)
	}
	defer done()
	sum, err := backup.CheckFile(context.Background(), path, strings.TrimSpace(os.Getenv("BACKUP_KEY")))
	if err != nil {
		return failed(err)
	}
	return printed(sum)
}

func rehearseBackup(ctx context.Context, cfg *config.Config, file string) int {
	path, done, err := fromStdin(file)
	if err != nil {
		return failed(err)
	}
	defer done()
	var res rehearsal.Result
	err = backup.Unpacked(ctx, path, strings.TrimSpace(os.Getenv("BACKUP_KEY")), func(d *db.DB) error {
		res = rehearsal.Check(ctx, d, cfg)
		return nil
	})
	if err != nil {
		return failed(err)
	}
	if printed(res) != 0 || res.Result != "PASS" {
		return 1
	}
	return 0
}

func importBackup(file string) int {
	path, done, err := fromStdin(file)
	if err != nil {
		return failed(err)
	}
	defer done()
	tokenKey := strings.TrimSpace(os.Getenv("IMPORT_TOKEN_KEY"))
	if keyFile := os.Getenv("KEY_FILE"); tokenKey == "" && keyFile != "" {
		b, err := os.ReadFile(keyFile)
		if err != nil {
			return failed(err)
		}
		tokenKey = strings.TrimSpace(string(b))
	}
	sum, err := backup.Import(context.Background(), backup.ImportOptions{
		File: path, BackupKey: strings.TrimSpace(os.Getenv("BACKUP_KEY")), TokenKey: tokenKey,
		DatabaseURL: os.Getenv("DATABASE_URL"), PGBin: os.Getenv("PG_BIN"), PlaidEnv: os.Getenv("PLAID_ENV"),
	})
	if err != nil {
		return failed(err)
	}
	return printed(sum)
}
