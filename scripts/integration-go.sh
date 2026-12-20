#!/bin/sh
# The API integration test against the Go server (server-go/) on a disposable database, locally:
#   ./scripts/integration-go.sh
# Starts a throwaway PostgreSQL in Docker (127.0.0.1:55433), builds and runs the Go server on 127.0.0.1:3098 (it seeds
# the demo data itself, like the Node server), runs tests/migrations-db.ts and tests/integration.ts, and removes
# everything again. It never touches staging or production: the container is named moneyrill-itest-go-*.
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

db=moneyrill-itest-go-db
work=$(mktemp -d)
cleanup() {
  [ -f "$work/pid" ] && kill "$(cat "$work/pid")" >/dev/null 2>&1 || true
  docker rm -f "$db" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT INT TERM
docker rm -f "$db" >/dev/null 2>&1 || true

echo "Starting a disposable PostgreSQL..."
docker run -d --name "$db" -e POSTGRES_USER=moneyrill -e POSTGRES_PASSWORD=ci-only -e POSTGRES_DB=moneyrill \
  -p 127.0.0.1:55433:5432 postgres:17-alpine >/dev/null
ready=0
for _ in $(seq 1 30); do
  if docker exec "$db" psql -U moneyrill -d moneyrill -c 'SELECT 1' >/dev/null 2>&1; then ready=1; break; fi
  sleep 1
done
[ "$ready" = 1 ] || { echo "PostgreSQL did not become ready." >&2; exit 1; }

echo "Migrations on an empty database..."
docker exec "$db" psql -U moneyrill -d moneyrill -c 'CREATE DATABASE migtest' >/dev/null
DATABASE_URL=postgres://moneyrill:ci-only@127.0.0.1:55433/migtest npx tsx tests/migrations-db.ts

echo "Building the Go server..."
go build -o "$work/server" ./server-go/cmd/moneyrill-server
DATABASE_URL="postgres://moneyrill:ci-only@127.0.0.1:55433/moneyrill?sslmode=disable" APP_ENV=staging PLAID_ENV=sandbox \
  HOST=127.0.0.1 PORT=3098 PUBLIC_ORIGIN=http://127.0.0.1:3098 MARKET_DATA=false \
  TOKEN_KEY=0000000000000000000000000000000000000000000000000000000000000000 "$work/server" >"$work/server.log" 2>&1 &
echo $! >"$work/pid"
healthy=0
for _ in $(seq 1 60); do
  if curl -sf http://127.0.0.1:3098/api/health >/dev/null; then healthy=1; break; fi
  sleep 1
done
[ "$healthy" = 1 ] || { echo "The Go server did not start:" >&2; tail -30 "$work/server.log" >&2; exit 1; }

echo "API integration test (Go server)..."
DATABASE_URL=postgres://moneyrill:ci-only@127.0.0.1:55433/moneyrill APP_ENV=staging PLAID_ENV=sandbox \
  TEST_BASE_URL=http://127.0.0.1:3098 npx tsx tests/integration.ts
echo "Integration test passed against the Go server (disposable database removed)."
