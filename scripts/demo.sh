#!/bin/bash
# The public demo server on Cloudflare, with made-up data only (src/demo/README.md).
#   ./scripts/demo.sh build        the server as WebAssembly and a new demo database, dated today
#   ./scripts/demo.sh dev          build, and run it on this computer: http://localhost:3013
#   ./scripts/demo.sh passphrase   set the demo's passphrase (asks for it; Cloudflare keeps it)
#   ./scripts/demo.sh deploy       build, and publish it: changes visitors made are gone and the dates are today's
# It never touches staging, production or the installed Mac app, and uses no Plaid keys.
set -euo pipefail
cd "$(dirname "$0")/.."
PATH="/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin:/usr/bin:/bin:$PATH"
export WRANGLER_SEND_METRICS=false WRANGLER_HIDE_BANNER=true
out=src/demo/build port=3013 seed_port=3014

wrangler() { npx --yes wrangler@4.177.0 "$@" --config src/demo/wrangler.jsonc; }

build() {
  mkdir -p "$out"
  cp "$(go env GOROOT)/lib/wasm/wasm_exec.js" "$out/"
  GOOS=js GOARCH=wasm go build -trimpath -ldflags "-s -w" -o "$out/server.wasm" ./src/server/cmd/demo-worker
  # The real server makes the demo data, in a throwaway folder and with an empty environment.
  work="$(mktemp -d)"
  trap 'kill "${server:-}" 2>/dev/null || true; rm -rf "$work"' EXIT
  go build -o "$work/server" ./src/server/cmd/moneyrill-server
  (cd "$work" && exec env -i DATABASE_URL="sqlite:$work/demo.db" PORT="$seed_port" \
    PUBLIC_ORIGIN="http://localhost:$seed_port" MARKET_DATA=off ./server) >"$work/log" 2>&1 &
  server=$!
  ready=0
  for _ in $(seq 1 60); do
    if ! kill -0 "$server" 2>/dev/null; then break; fi
    if curl -sf "http://127.0.0.1:$seed_port/api/health" >/dev/null; then ready=1; break; fi
    sleep 0.5
  done
  [ "$ready" = 1 ] || { echo "The server that makes the demo data did not start:" >&2; tail -20 "$work/log" >&2; exit 1; }
  kill "$server" && wait "$server" || true # closing folds everything into the one file
  [ ! -s "$work/demo.db-wal" ] || { echo "The demo database was not closed." >&2; exit 1; }
  mv "$work/demo.db" "$out/demo.db"
  rm -rf "$work"
  trap - EXIT
  echo "Built $out: server.wasm $(($(wc -c <"$out/server.wasm") / 1048576)) MB, demo.db $(($(wc -c <"$out/demo.db") / 1024)) KB"
}

case "${1:-}" in
  build) build ;;
  dev)
    build
    vars=src/demo/.dev.vars
    [ -e "$vars" ] || (umask 077; echo "DEMO_PASSPHRASE=$(openssl rand -hex 16)" >"$vars")
    echo "The passphrase is in $vars"
    wrangler dev --ip 127.0.0.1 --port "$port" ;;
  passphrase) wrangler secret put DEMO_PASSPHRASE ;;
  deploy) build; wrangler deploy ;;
  *) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
