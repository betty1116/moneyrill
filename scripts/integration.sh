#!/bin/sh
# The server's tests that need a database, and the API integration test, on a disposable PostgreSQL:
#   ./scripts/integration.sh
# Starts a throwaway PostgreSQL in Docker (127.0.0.1:55433), runs the Go tests on one empty database, then builds the
# server, runs it on another (127.0.0.1:3098, with the demo data it seeds itself) and on a SQLite file (127.0.0.1:3097),
# and runs tests/integration.ts against both. Everything is removed again. It never touches staging or production: the container is named moneyrill-itest-db.
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

db=moneyrill-itest-db
work=$(mktemp -d)
cleanup() {
  for pid in "$work"/*.pid; do
    [ -f "$pid" ] && kill "$(cat "$pid")" >/dev/null 2>&1 || true
  done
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

echo "Server tests on an empty database..."
docker exec "$db" psql -U moneyrill -d moneyrill -c 'CREATE DATABASE gotest' >/dev/null
TEST_DATABASE_URL="postgres://moneyrill:ci-only@127.0.0.1:55433/gotest?sslmode=disable" npm run --silent test:go

echo "Building the server..."
go build -o "$work/server" ./src/server/cmd/moneyrill-server
go build -tags itest -o "$work/itest-helper" ./src/server/cmd/itest-helper

# api NAME PORT DATABASE_URL: a server on its own database, and the API integration test against it.
api() {
  export DATABASE_URL="$3" APP_ENV=staging PLAID_ENV=sandbox
  HOST=127.0.0.1 PORT="$2" PUBLIC_ORIGIN="http://127.0.0.1:$2" MARKET_DATA=off \
    TOKEN_KEY=0000000000000000000000000000000000000000000000000000000000000000 "$work/server" >"$work/$1.log" 2>&1 &
  server=$!
  echo "$server" >"$work/$1.pid"
  healthy=0
  for _ in $(seq 1 60); do
    if curl -sf "http://127.0.0.1:$2/api/health" >/dev/null; then healthy=1; break; fi
    sleep 1
  done
  [ "$healthy" = 1 ] || { echo "The server on $1 did not start:" >&2; tail -30 "$work/$1.log" >&2; return 1; }
  ITEST_HELPER="$work/itest-helper" TEST_BASE_URL="http://127.0.0.1:$2" npx tsx tests/integration.ts || return 1
  kill "$server"
}

echo "API integration test, on PostgreSQL and on SQLite..."
api PostgreSQL 3098 "postgres://moneyrill:ci-only@127.0.0.1:55433/moneyrill?sslmode=disable" >"$work/PostgreSQL.out" 2>&1 &
postgres=$!
api SQLite 3097 "sqlite:$work/itest.db" >"$work/SQLite.out" 2>&1 &
sqlite=$!
failed=0
wait "$postgres" || failed=1
wait "$sqlite" || failed=1
for on in PostgreSQL SQLite; do
  echo "On $on:"
  cat "$work/$on.out"
done
[ "$failed" = 0 ] || { echo "The API integration test failed." >&2; exit 1; }
echo "Server tests and integration test passed (disposable databases removed)."
