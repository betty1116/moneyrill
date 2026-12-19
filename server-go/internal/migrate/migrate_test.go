package migrate

import (
	"context"
	"os"
	"strings"
	"testing"

	"github.com/jackc/pgx/v5/pgxpool"

	moneyrill "github.com/betty1116/moneyrill"
)

func TestOrderNumberedWithoutGaps(t *testing.T) {
	got, err := Order([]string{"002_b.sql", "001_a.sql", "README.md"})
	if err != nil || strings.Join(got, ",") != "001_a.sql,002_b.sql" {
		t.Fatalf("%v %v", got, err)
	}
	if got, err := Order([]string{"README.md"}); err != nil || len(got) != 0 {
		t.Fatalf("%v %v", got, err)
	}
	for _, bad := range [][]string{{"001_a.sql", "003_c.sql"}, {"002_a.sql"}, {"001_A.sql"}, {"1_a.sql"}} {
		if _, err := Order(bad); err == nil {
			t.Errorf("%v should fail", bad)
		}
	}
}

func TestChecksumIsSha256Hex(t *testing.T) {
	// echo -n x | shasum -a 256
	if got := Checksum("x"); got != "2d711642b726b04401627ca9fbac32f5c8530fb1903cc4db02258717921a4881" {
		t.Fatal(got)
	}
}

// The embedded folder is the repository's own server/db/migrations.
func TestEmbeddedMigrationsAreValid(t *testing.T) {
	entries, err := moneyrill.Migrations.ReadDir("server/db/migrations")
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, e := range entries {
		names = append(names, e.Name())
	}
	files, err := Order(names)
	if err != nil || len(files) < 16 {
		t.Fatalf("%d files, %v", len(files), err)
	}
}

// Needs a disposable database: TEST_DATABASE_URL=postgres://user:pw@127.0.0.1:PORT/db go test ./...
func TestRunAgainstDisposableDatabase(t *testing.T) {
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	ctx := context.Background()
	pool, err := pgxpool.New(ctx, url)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	run := func(env string, prod bool) error {
		return Run(ctx, pool, moneyrill.Migrations, "server/db/migrations", env, prod)
	}
	if err := run("sandbox", false); err != nil {
		t.Fatal(err)
	}
	if err := run("sandbox", false); err != nil { // second run: nothing to apply
		t.Fatal(err)
	}
	var n int
	if err := pool.QueryRow(ctx, "SELECT count(*) FROM schema_migrations").Scan(&n); err != nil || n < 16 {
		t.Fatalf("applied %d, %v", n, err)
	}
	if err := run("production", true); err == nil {
		t.Fatal("a sandbox database must refuse production")
	}
	var real string
	if err := pool.QueryRow(ctx, "SELECT checksum FROM schema_migrations WHERE version='001_baseline.sql'").Scan(&real); err != nil {
		t.Fatal(err)
	}
	if _, err := pool.Exec(ctx, "UPDATE schema_migrations SET checksum='0' WHERE version='001_baseline.sql'"); err != nil {
		t.Fatal(err)
	}
	err = run("sandbox", false)
	// Put it back: other tests share this database.
	if _, e := pool.Exec(ctx, "UPDATE schema_migrations SET checksum=$1 WHERE version='001_baseline.sql'", real); e != nil {
		t.Fatal(e)
	}
	if err == nil || !strings.Contains(err.Error(), "changed after it was applied") {
		t.Fatalf("an edited migration must be refused: %v", err)
	}
}
