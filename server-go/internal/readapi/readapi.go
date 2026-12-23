// Package readapi holds the read-only data routes, one function each, with the same queries and the same JSON as the
// Node services they replace (server/services/*.ts).
package readapi

import (
	"context"
	"encoding/json"
	"errors"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/betty1116/moneyrill/server-go/internal/config"
	"github.com/betty1116/moneyrill/server-go/internal/pgjson"
)

// API is what the routes need.
type API struct {
	DB  *pgxpool.Pool
	Cfg *config.Config
}

// setting reads one settings.value (jsonb) as raw JSON, or nil when the key is absent.
func (a API) setting(ctx context.Context, key string) (json.RawMessage, error) {
	var raw []byte
	err := a.DB.QueryRow(ctx, `SELECT value FROM settings WHERE key=$1`, key).Scan(&raw)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil
	}
	return raw, err
}

func obj(kv ...any) pgjson.Row {
	var r pgjson.Row
	for i := 0; i+1 < len(kv); i += 2 {
		r.Set(kv[i].(string), kv[i+1])
	}
	return r
}
