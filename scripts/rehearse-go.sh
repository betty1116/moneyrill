#!/bin/sh
# Rehearse the Go server on a copy of production, before it replaces the Node server there:
#   ./scripts/rehearse-go.sh [backup-file]        (default: the newest backups/encrypted/production-*.dump.enc)
# The backup is restored twice into a throwaway PostgreSQL (never the live database): the Node server (the release
# image, in Docker, published on 127.0.0.1 only) runs on one copy and the Go server on the other. On both copies the
# saved passphrase is replaced by a throwaway one so scripts/api-snapshot.py can sign in; it compares their answers and
# prints only hashes, never amounts. No Plaid keys are given, so neither server can reach a bank. Everything is removed.
# MONEYRILL_HOME: the checkout that holds backups/ and secrets/ (default: this one). NODE_IMAGE: the Node image to compare
# with (default: the staged one).
set -eu
cd "$(dirname "$0")/.."
code="$PWD"
home="${MONEYRILL_HOME:-$PWD}"
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin:/usr/bin:/bin:$PATH"
file="${1:-$(ls -1t "$home"/backups/encrypted/production-*.dump.enc | head -1)}"
node_image="${NODE_IMAGE:-$(cat "$home/.releases/staging-image")}"
db=moneyrill-rehearsal-db; net=moneyrill-rehearsal-net; node=moneyrill-rehearsal-node
work="$(mktemp -d)"
cleanup() {
  if [ -f "$work/go.pid" ]; then
    pid="$(cat "$work/go.pid")"
    kill "$pid" >/dev/null 2>&1 || true
    sleep 2
    kill -9 "$pid" >/dev/null 2>&1 || true
  fi
  docker rm -f "$node" "$db" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT INT TERM
cleanup; work="$(mktemp -d)"

echo "Restoring $(basename "$file") twice into a throwaway database..."
docker network create "$net" >/dev/null
docker run -d --name "$db" --network "$net" -e POSTGRES_USER=rehearsal -e POSTGRES_PASSWORD=rehearsal-only \
  -e POSTGRES_DB=postgres -p 127.0.0.1:55497:5432 postgres:17-alpine >/dev/null
for _ in $(seq 1 30); do docker exec "$db" psql -U rehearsal -d postgres -c 'SELECT 1' >/dev/null 2>&1 && break; sleep 1; done
for copy in node_copy go_copy; do
  docker exec "$db" createdb -U rehearsal "$copy"
  openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass "file:$home/secrets/backup.key" -in "$file" |
    docker exec -i "$db" pg_restore -U rehearsal -d "$copy" --no-owner --no-acl
  docker exec "$db" psql -U rehearsal -d "$copy" -qc "DELETE FROM settings WHERE key='auth_passphrase'; DELETE FROM sessions;"
done
docker exec "$db" psql -U rehearsal -d node_copy -Atc "SELECT 'Copy: '||(SELECT count(*) FROM accounts)||' accounts, '||(SELECT count(*) FROM transactions)||' transactions, '||(SELECT count(*) FROM connections)||' connections'"

echo "Starting Node ($node_image) and Go..."
docker run -d --name "$node" --network "$net" -p 127.0.0.1:3081:3002 -e TZ=UTC \
  -e DATABASE_URL=postgres://rehearsal:rehearsal-only@$db:5432/node_copy -e APP_ENV=production -e PLAID_ENV=production \
  -e PUBLIC_ORIGIN=http://localhost:3080 -e MARKET_DATA=false "$node_image" >/dev/null
[ -f dist/index.html ] || npm run build >/dev/null # the Go server embeds the web UI
go build -tags embedui -o "$work/server" ./server-go/cmd/moneyrill-server
(cd "$work" && exec env DATABASE_URL="postgres://rehearsal:rehearsal-only@127.0.0.1:55497/go_copy?sslmode=disable" \
  APP_ENV=production PLAID_ENV=production HOST=127.0.0.1 PORT=3082 PUBLIC_ORIGIN=http://localhost:3080 MARKET_DATA=false \
  TOKEN_KEY=0000000000000000000000000000000000000000000000000000000000000000 ./server >server.log 2>&1) &
echo $! >"$work/go.pid" # the server itself (exec), so cleanup stops it
for port in 3081 3082; do
  for _ in $(seq 1 60); do curl -sf "http://127.0.0.1:$port/api/health" >/dev/null && break; sleep 1; done
  curl -sf "http://127.0.0.1:$port/api/health" >/dev/null || { echo "The server on $port did not start" >&2; docker logs --tail 20 "$node" >&2; tail -20 "$work/server.log" >&2; exit 1; }
done

# One throwaway passphrase for both copies (they must be signed in the same way).
pass="$(openssl rand -hex 16)"
for port in 3081 3082; do
  curl -sf -H 'Content-Type: application/json' -H "Origin: http://localhost:3080" --data "{\"passphrase\":\"$pass\"}" \
    "http://127.0.0.1:$port/api/auth/setup" >/dev/null || { echo "Could not set the throwaway passphrase on $port" >&2; exit 1; }
done

# api-snapshot keeps its baseline per port: serve both on the same port through a tiny forwarder would be more code than
# copying the file, so take the Node baseline on 3081 and compare Go's answers against it.
cd "$work"
printf '%s\n' "$pass" | python3 "$code/scripts/api-snapshot.py" 3081 baseline --passphrase-stdin
cp .api-snapshot-3081.json .api-snapshot-3082.json
printf '%s\n' "$pass" | python3 "$code/scripts/api-snapshot.py" 3082 compare --passphrase-stdin
echo "Where the exports differ (names only):"
printf '%s\n' "$pass" | python3 "$code/scripts/compare-export.py" 3081 3082
