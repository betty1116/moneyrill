package backup

import (
	"context"
	"encoding/json"
	"errors"
	"strings"

	"github.com/jackc/pgx/v5"

	"github.com/betty1116/moneyrill/server-go/internal/tokencrypto"
)

// The Mac app keeps its keys only in the Keychain, where they can be deleted. So the database holds a copy of them,
// encrypted with the recovery key (the key that also encrypts the backups, and the only one the owner saves). Being in
// the database it is in every backup too: a backup and the recovery key bring back everything, bank connections included.
const keyCopySetting = "key_copy"

// Keys is what the locked copy holds.
type Keys struct {
	TokenKey      string `json:"tokenKey"` // opens the bank connections
	PlaidClientID string `json:"plaidClientId,omitempty"`
	PlaidSecret   string `json:"plaidSecret,omitempty"`
}

// KeyStatus says what would be lost without the keys.
type KeyStatus struct {
	Connections int  `json:"connections"` // bank connections in use
	HasCopy     bool `json:"hasCopy"`
}

// ErrNoMatch is a key that is neither the recovery key nor the key of the bank connections.
var ErrNoMatch = errors.New("This key does not open the saved keys or the bank connections.")

type querier interface {
	Query(ctx context.Context, sql string, args ...any) (pgx.Rows, error)
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

func sealKeys(recoveryKey string, k Keys) (string, error) {
	key, err := tokencrypto.ParseKey(recoveryKey, "the recovery key")
	if err != nil {
		return "", err
	}
	b, err := json.Marshal(k)
	if err != nil {
		return "", err
	}
	return tokencrypto.Encrypt(key, string(b))
}

func openKeys(recoveryKey, sealed string) (Keys, error) {
	var k Keys
	key, err := tokencrypto.ParseKey(recoveryKey, "the recovery key")
	if err != nil {
		return k, err
	}
	text, err := tokencrypto.Decrypt(key, sealed)
	if err != nil {
		return k, err
	}
	return k, json.Unmarshal([]byte(text), &k)
}

// readKeyCopy is the locked copy, "" when there is none.
func readKeyCopy(ctx context.Context, db querier) (string, error) {
	var sealed string
	err := db.QueryRow(ctx, "SELECT value #>> '{}' FROM settings WHERE key='"+keyCopySetting+"'").Scan(&sealed)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", nil
	}
	return sealed, err
}

// connectionsOpened counts the bank connections in use, and those the token key opens.
func connectionsOpened(ctx context.Context, db querier, tokenKey string) (opened, all int, err error) {
	key, keyErr := tokencrypto.ParseKey(tokenKey, "the bank key")
	rows, err := db.Query(ctx, "SELECT token FROM connections WHERE disconnected_at IS NULL")
	if err != nil {
		return 0, 0, err
	}
	defer rows.Close()
	for rows.Next() {
		var token string
		if err := rows.Scan(&token); err != nil {
			return 0, 0, err
		}
		all++
		if keyErr == nil {
			if _, err := tokencrypto.Decrypt(key, token); err == nil {
				opened++
			}
		}
	}
	return opened, all, rows.Err()
}

// SaveKeyCopy keeps the locked copy up to date. It never replaces a copy with a token key that opens none of the bank
// connections: the old copy may be the only way back to them. Plaid keys missing now are kept from the copy.
func SaveKeyCopy(ctx context.Context, db *pgx.Conn, recoveryKey string, k Keys) error {
	if _, err := tokencrypto.ParseKey(k.TokenKey, "TOKEN_KEY"); err != nil {
		return err
	}
	opened, all, err := connectionsOpened(ctx, db, k.TokenKey)
	if err != nil {
		return err
	}
	if all > 0 && opened == 0 {
		return errors.New("the token key opens none of the bank connections, so no copy of it was made")
	}
	sealed, err := readKeyCopy(ctx, db)
	if err != nil {
		return err
	}
	if sealed != "" {
		if old, err := openKeys(recoveryKey, sealed); err == nil {
			if k.PlaidClientID == "" && k.PlaidSecret == "" {
				k.PlaidClientID, k.PlaidSecret = old.PlaidClientID, old.PlaidSecret
			}
			if old == k {
				return nil
			}
		}
	}
	if sealed, err = sealKeys(recoveryKey, k); err != nil {
		return err
	}
	_, err = db.Exec(ctx, `INSERT INTO settings(key,value) VALUES($1,to_jsonb($2::text)) ON CONFLICT (key) DO UPDATE SET value=excluded.value`, keyCopySetting, sealed)
	return err
}

// SaveKeyCopyTo is SaveKeyCopy on a connection of its own.
func SaveKeyCopyTo(ctx context.Context, databaseURL, recoveryKey string, k Keys) error {
	db, err := pgx.Connect(ctx, databaseURL)
	if err != nil {
		return err
	}
	defer db.Close(ctx)
	return SaveKeyCopy(ctx, db, recoveryKey, k)
}

// Status is asked when keys are missing from the Keychain. A database that was never used has nothing to lose.
func Status(ctx context.Context, databaseURL string) (KeyStatus, error) {
	var s KeyStatus
	db, err := pgx.Connect(ctx, databaseURL)
	if err != nil {
		return s, err
	}
	defer db.Close(ctx)
	var exists bool
	if err := db.QueryRow(ctx, "SELECT to_regclass('public.connections') IS NOT NULL AND to_regclass('public.settings') IS NOT NULL").Scan(&exists); err != nil || !exists {
		return s, err
	}
	if _, s.Connections, err = connectionsOpened(ctx, db, ""); err != nil {
		return s, err
	}
	sealed, err := readKeyCopy(ctx, db)
	s.HasCopy = sealed != ""
	return s, err
}

// Recovered is what an entered key gave back.
type Recovered struct {
	Keys
	// WasRecoveryKey: the key entered opened the locked copy. Otherwise it is the token key itself (production.key or
	// token.key of a Docker installation), checked against the bank connections.
	WasRecoveryKey bool `json:"wasRecoveryKey"`
}

// Recover turns the key the owner entered into the installation's keys. It changes nothing.
func Recover(ctx context.Context, databaseURL, entered string) (Recovered, error) {
	var r Recovered
	entered = strings.TrimSpace(entered)
	if _, err := tokencrypto.ParseKey(entered, "you entered"); err != nil {
		return r, errors.New("A key is 64 letters and digits: check that all of it was copied.")
	}
	db, err := pgx.Connect(ctx, databaseURL)
	if err != nil {
		return r, err
	}
	defer db.Close(ctx)
	sealed, err := readKeyCopy(ctx, db)
	if err != nil {
		return r, err
	}
	if sealed != "" {
		if k, err := openKeys(entered, sealed); err == nil {
			return Recovered{k, true}, nil
		}
	}
	opened, _, err := connectionsOpened(ctx, db, entered)
	if err != nil {
		return r, err
	}
	if opened == 0 {
		return r, ErrNoMatch
	}
	return Recovered{Keys{TokenKey: entered}, false}, nil
}
