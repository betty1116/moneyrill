package backup

import (
	"context"
	"encoding/json"
	"errors"
	"strings"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/tokencrypto"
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
func readKeyCopy(ctx context.Context, q db.Querier) (string, error) {
	return readSetting(ctx, q, keyCopySetting)
}

// readSetting is a setting that is a text, "" when there is none.
func readSetting(ctx context.Context, q db.Querier, key string) (text string, err error) {
	var raw []byte
	err = q.QueryRow(ctx, "SELECT value FROM settings WHERE key=$1", key).Scan(&raw)
	if errors.Is(err, db.ErrNoRows) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	return text, json.Unmarshal(raw, &text)
}

// connectionsOpened counts the bank connections in use, and those the token key opens.
func connectionsOpened(ctx context.Context, q db.Querier, tokenKey string) (opened, all int, err error) {
	key, keyErr := tokencrypto.ParseKey(tokenKey, "the bank key")
	rows, err := q.Query(ctx, "SELECT token FROM connections WHERE disconnected_at IS NULL")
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
func SaveKeyCopy(ctx context.Context, q *db.DB, recoveryKey string, k Keys) error {
	if _, err := tokencrypto.ParseKey(k.TokenKey, "TOKEN_KEY"); err != nil {
		return err
	}
	opened, all, err := connectionsOpened(ctx, q, k.TokenKey)
	if err != nil {
		return err
	}
	if all > 0 && opened == 0 {
		return errors.New("the token key opens none of the bank connections, so no copy of it was made")
	}
	sealed, err := readKeyCopy(ctx, q)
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
	value, err := json.Marshal(sealed)
	if err != nil {
		return err
	}
	_, err = q.Exec(ctx, `INSERT INTO settings(key,value) VALUES($1,$2) ON CONFLICT (key) DO UPDATE SET value=excluded.value`, keyCopySetting, string(value))
	return err
}

// SaveKeyCopyTo is SaveKeyCopy on a connection of its own.
func SaveKeyCopyTo(ctx context.Context, databaseURL, recoveryKey string, k Keys) error {
	q, err := db.Open(ctx, databaseURL)
	if err != nil {
		return err
	}
	defer q.Close()
	return SaveKeyCopy(ctx, q, recoveryKey, k)
}

// Status is asked when keys are missing from the Keychain. A database that was never used has nothing to lose.
func Status(ctx context.Context, databaseURL string) (KeyStatus, error) {
	var s KeyStatus
	q, err := db.Open(ctx, databaseURL)
	if err != nil {
		return s, err
	}
	defer q.Close()
	for _, table := range []string{"connections", "settings"} {
		if exists, err := db.TableExists(ctx, q, table); err != nil || !exists {
			return s, err
		}
	}
	if _, s.Connections, err = connectionsOpened(ctx, q, ""); err != nil {
		return s, err
	}
	sealed, err := readKeyCopy(ctx, q)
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
	q, err := db.Open(ctx, databaseURL)
	if err != nil {
		return r, err
	}
	defer q.Close()
	sealed, err := readKeyCopy(ctx, q)
	if err != nil {
		return r, err
	}
	if sealed != "" {
		if k, err := openKeys(entered, sealed); err == nil {
			return Recovered{k, true}, nil
		}
	}
	opened, _, err := connectionsOpened(ctx, q, entered)
	if err != nil {
		return r, err
	}
	if opened == 0 {
		return r, ErrNoMatch
	}
	return Recovered{Keys{TokenKey: entered}, false}, nil
}
