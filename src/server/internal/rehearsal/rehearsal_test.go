package rehearsal_test

import (
	"context"
	"testing"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/config"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/db/dbtest"
	"github.com/betty1116/moneyrill/src/server/internal/migrate"
	"github.com/betty1116/moneyrill/src/server/internal/rehearsal"
	"github.com/betty1116/moneyrill/src/server/internal/seed"
)

func TestRehearsal(t *testing.T) {
	ctx := context.Background()
	cfg := &config.Config{AppEnv: "staging", PlaidEnv: "sandbox"}
	seeded := func(t *testing.T) *db.DB {
		d := dbtest.SQLite(t)
		if err := migrate.Run(ctx, d, "sandbox", false); err != nil {
			t.Fatal(err)
		}
		if err := seed.Run(ctx, d, time.Now()); err != nil {
			t.Fatal(err)
		}
		return d
	}
	d := seeded(t)
	if r := rehearsal.Check(ctx, d, cfg); r.Result != "PASS" || r.Rows["accounts"] == 0 {
		t.Fatalf("%+v", r)
	}
	for name, sql := range map[string]string{
		"a net worth that recomputing does not reproduce": "UPDATE daily_net_worth SET net_worth='1.00000000'",
		"a migration that was changed after it ran":       "UPDATE schema_migrations SET checksum='other'",
	} {
		d := seeded(t)
		if _, err := d.Exec(ctx, sql); err != nil {
			t.Fatal(err)
		}
		if r := rehearsal.Check(ctx, d, cfg); r.Result != "FAIL" || r.Reason == "" {
			t.Errorf("%s: %+v", name, r)
		}
	}
	if r := rehearsal.Check(ctx, seeded(t), &config.Config{AppEnv: "production", PlaidEnv: "production", Production: true}); r.Result != "FAIL" {
		t.Errorf("a staging database is not production: %+v", r)
	}
}
