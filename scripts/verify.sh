#!/bin/bash
# The local gate: checks this commit according to what it changes since origin/main, and records it as verified.
#   ./scripts/verify.sh            run what is needed, side by side
#   ./scripts/verify.sh --full     run everything, with all the iPhone UI tests (before a release)
#   ./scripts/verify.sh --plan     only say what would run
#   ./scripts/verify.sh --status   was this exact commit verified? (exit 0 yes, 1 no)
#
#   docs         format only, when nothing but documentation changed
#   ui           npm run check: format, lint, types, unit and UI tests (anything else)
#   secrets      scan-secrets.sh (always)
#   server       integration.sh: the Go tests and the API test, on PostgreSQL and SQLite
#   image        docker build
#   iphone       package tests, build, and the launch and sign-in UI tests against a demo server; --full: every UI test
#   mac          src/app/scripts/release-mac.sh --dry-run: a release build that starts on throwaway data
#
# It never touches staging, production or the installed Mac app. Logs: .releases/verify/. The record is in
# .releases/history.log of the main checkout, whichever worktree this runs in; ship.sh and merge-pr.sh read it.
set -euo pipefail
cd "$(dirname "$0")/.."
PATH="$HOME/.orbstack/bin:/opt/homebrew/bin:/usr/local/bin:/usr/local/go/bin:/usr/bin:/bin:$PATH"

# The names of the checks for the changed files on stdin, one per line.
checks() {
  awk '
    { any = 1 }
    /^(docs\/|LICENSE$)/ || /\.md$/ { next }
    { code = 1 }
    /^src\/server\// || /^go\.(mod|sum)$/ || /^[^\/]+\.go$/ || /^tests\/integration\.ts$/ || /^scripts\/integration\.sh$/ { server = 1 }
    /^Dockerfile$/ || /^\.dockerignore$/ || /^package-lock\.json$/ || /^go\.(mod|sum)$/ { image = 1 }
    # The iPhone app reads what these packages answer.
    /^src\/app\/(iOS|Shared|MoneyrillKit|scripts)\// || /^src\/server\/internal\/(httpapi|readapi|writeapi|overview)\// { iphone = 1 }
    # The Mac app holds the server and shares the screens of the iPhone app.
    /^src\/app\/(macOS|Shared|MoneyrillKit|scripts)\// || /^src\/server\/(migrations|cmd\/)/ || /^go\.mod$/ { mac = 1 }
    END {
      if (!any) exit
      print "secrets"; print (code ? "ui" : "docs")
      if (server) print "server"
      if (image) print "image"
      if (iphone) print "iphone"
      if (mac) print "mac"
    }'
}

shared="$(cd "$(git rev-parse --git-common-dir)/.." && pwd)/.releases"
head="$(git rev-parse HEAD)"
full=0 plan=0
case "${1:-}" in
  '') ;;
  --full) full=1 ;;
  --plan) plan=1 ;;
  --checks) checks; exit 0 ;; # for the tests: the changed files on stdin
  --status)
    if grep -q " VERIFIED $head\$" "$shared/history.log" 2>/dev/null; then echo "Verified: $(git log -1 --format='%h %s')"; exit 0; fi
    echo "Not verified: $(git log -1 --format='%h %s')"; exit 1 ;;
  *) sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac

git fetch -q origin 2>/dev/null || echo "(could not reach GitHub; comparing with the main fetched last)"
if [ "$plan" = 0 ]; then
  [ -z "$(git status --porcelain)" ] || { echo "Uncommitted changes: commit them first, the gate is per commit." >&2; exit 1; }
  git merge-base --is-ancestor origin/main HEAD || { echo "origin/main has moved on: git rebase origin/main, then verify again." >&2; exit 1; }
fi
if [ "$full" = 1 ]; then list="secrets ui server image iphone mac"
else list="$(git diff --name-only "$(git merge-base origin/main HEAD)" HEAD | checks | tr '\n' ' ')"; fi
[ -n "$list" ] || { echo "Nothing differs from origin/main. Use --full to check it all."; exit 0; }
echo "Checks for $(git log -1 --format='%h %s'): $list"
[ "$plan" = 0 ] || exit 0

logs="$PWD/.releases/verify"
mkdir -p "$logs" "$shared"
for c in $list; do echo "did not run" >"$logs/$c.exit"; done

iphone() {
  mine=0
  curl -sf http://127.0.0.1:3012/api/health >/dev/null 2>&1 || mine=1
  rc=0
  { ./src/app/scripts/demo-server.sh start && ./src/app/scripts/test.sh "$([ "$full" = 1 ] && echo --ui || echo --smoke)"; } || rc=$?
  [ "$mine" = 0 ] || ./src/app/scripts/demo-server.sh stop
  return "$rc"
}
check() {
  case "$1" in
    secrets) ./scripts/scan-secrets.sh ;;
    docs) npm run --silent format:check ;;
    ui) npm run --silent check ;;
    server) ./scripts/integration.sh ;;
    image) docker build -q . ;;
    iphone) iphone ;;
    mac) src/app/scripts/release-mac.sh --dry-run ;;
  esac
}
# lane CHECK...: the ones in the list, one after the other.
lane() {
  for c in "$@"; do
    case " $list " in *" $c "*) ;; *) continue ;; esac
    start=$SECONDS rc=0
    check "$c" >"$logs/$c.log" 2>&1 || rc=$?
    echo "$rc" >"$logs/$c.exit"
    if [ "$rc" = 0 ]; then echo "  passed  $c ($((SECONDS - start)) s)"; else echo "  FAILED  $c ($((SECONDS - start)) s): .releases/verify/$c.log"; fi
  done
}
# Three lanes: two Xcode builds at once, or two Docker builds, only slow each other down.
lane secrets docs ui &
lane server image &
lane iphone mac &
trap 'trap - INT TERM; kill 0' INT TERM
wait

failed=""
for c in $list; do
  [ "$(cat "$logs/$c.exit")" = 0 ] || failed="$failed $c"
done
if [ -n "$failed" ]; then
  for c in $failed; do printf '\n== %s\n' "$c"; tail -25 "$logs/$c.log" 2>/dev/null || true; done >&2
  echo "NOT verified. Failed:$failed" >&2
  exit 1
fi
[ "$(git rev-parse HEAD)" = "$head" ] && [ -z "$(git status --porcelain)" ] || { echo "NOT verified: the files changed while the checks ran." >&2; exit 1; }
printf '%s VERIFIED %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$head" >>"$shared/history.log"
echo "Verified $(git log -1 --format='%h %s')."
