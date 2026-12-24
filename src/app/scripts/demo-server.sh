#!/bin/sh
# A throwaway Moneyrill with made-up data, for developing and testing the iOS app.
#   ./src/app/scripts/demo-server.sh start|stop|reset
#   ./src/app/scripts/demo-server.sh large|small   every amount 40 times bigger, and back: for checking that millions fit
# Runs the app and its own PostgreSQL in Docker, published on 127.0.0.1:3012 only, with a random passphrase kept in
# src/app/.demo/passphrase (never printed). It never touches staging or production: everything is named moneyrill-iosdemo-*.
set -eu
cd "$(dirname "$0")/../../.."
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

net=moneyrill-iosdemo-net; db=moneyrill-iosdemo-db; app=moneyrill-iosdemo-app; image=moneyrill-iosdemo
port=3012; url="http://127.0.0.1:$port"; secret=src/app/.demo/passphrase

stop() {
  docker rm -f -v "$app" "$db" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
  docker rmi "$image" >/dev/null 2>&1 || true
  rm -rf src/app/.demo
}

start() {
  if curl -sf "$url/api/health" >/dev/null 2>&1 && [ -r "$secret" ]; then
    echo "Demo server already running at http://localhost:$port"
    return
  fi
  stop
  echo "Building the app image..."
  docker build -q -t "$image" . >/dev/null
  echo "Starting a disposable PostgreSQL and the app..."
  docker network create "$net" >/dev/null
  docker run -d --name "$db" --network "$net" \
    -e POSTGRES_USER=moneyrill -e POSTGRES_PASSWORD=password -e POSTGRES_DB=moneyrill postgres:17-alpine >/dev/null
  ready=0
  for _ in $(seq 1 30); do
    if docker exec "$db" psql -U moneyrill -d moneyrill -c 'SELECT 1' >/dev/null 2>&1; then ready=1; break; fi
    sleep 1
  done
  [ "$ready" = 1 ] || { echo "PostgreSQL did not become ready." >&2; exit 1; }
  docker run -d --name "$app" --network "$net" -p "127.0.0.1:$port:3002" \
    -e DATABASE_URL="postgres://moneyrill:password@$db:5432/moneyrill" \
    -e APP_ENV=staging -e PLAID_ENV=sandbox -e MARKET_DATA=off -e PUBLIC_ORIGIN="http://localhost:$port" "$image" >/dev/null
  healthy=0
  for _ in $(seq 1 60); do
    if curl -sf "$url/api/health" >/dev/null; then healthy=1; break; fi
    sleep 1
  done
  [ "$healthy" = 1 ] || { echo "The app did not start:" >&2; docker logs --tail 30 "$app" >&2; exit 1; }

  mkdir -p src/app/.demo
  (umask 077; openssl rand -hex 24 | tr -d '\n' > "$secret")
  # The passphrase travels on standard input, never as an argument.
  status="$(printf '{"passphrase":"%s"}' "$(cat "$secret")" |
    curl -s -o /dev/null -w '%{http_code}' -H 'Content-Type: application/json' --data-binary @- "$url/api/auth/setup")"
  [ "$status" = 200 ] || { echo "Could not create the passphrase (HTTP $status)." >&2; exit 1; }
  echo "Demo server ready at http://localhost:$port (passphrase in $secret)"
}

# Multiplies what is in the disposable database; a marker file keeps it from being done twice.
scale() {
  docker exec "$db" psql -q -v ON_ERROR_STOP=1 -U moneyrill -d moneyrill -c "
    BEGIN;
    UPDATE balance_observations SET current_balance = current_balance * $1;
    UPDATE balance_snapshots SET current_balance = current_balance * $1, holdings_adjustment = holdings_adjustment * $1;
    UPDATE daily_net_worth SET net_worth = net_worth * $1, assets = assets * $1, liabilities = liabilities * $1;
    UPDATE holding_snapshots SET value = value * $1, cost_basis = cost_basis * $1, quantity = quantity * $1;
    UPDATE investment_transactions SET quantity = quantity * $1, amount = amount * $1;
    UPDATE transactions SET amount = amount * $1;
    COMMIT;"
}

case "${1:-}" in
  start) start ;;
  stop) stop; echo "Demo server removed." ;;
  reset) stop; start ;;
  large) start; [ -e src/app/.demo/large ] || { scale 40; touch src/app/.demo/large; }; echo "Demo amounts are large." ;;
  small) if [ -e src/app/.demo/large ]; then scale 0.025; rm src/app/.demo/large; fi; echo "Demo amounts are as usual." ;;
  *) echo "Usage: $0 start|stop|reset|large|small" >&2; exit 2 ;;
esac
