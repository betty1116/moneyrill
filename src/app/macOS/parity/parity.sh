#!/bin/bash
# Screenshots of each page on the web and in the Mac app, at the same window size, for README.md.
#   src/app/macOS/parity/parity.sh [name]      (all pages, or the one named, e.g. 04-account-brokerage)
# Needs, all on throwaway data (never staging or production):
#   WEB_URL      a web copy with the demo data (default http://localhost:3094)
#   WEB_COOKIE   a file holding its sign-in cookie, "sw_session=…"
#   MAC_RENDER   the Mac render script (default render-mac.sh here, which needs a Debug build)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$HERE/shots
mkdir -p "$OUT"
W=${WEB_URL:-http://localhost:3094}
COOKIE=${WEB_COOKIE:?set WEB_COOKIE to the sign-in cookie file}
RENDER=${MAC_RENDER:-$HERE/render-mac.sh}
SNAP=$OUT/.websnap
[ "$SNAP" -nt "$HERE/websnap.swift" ] || swiftc -O "$HERE/websnap.swift" -o "$SNAP"
TX="document.querySelector('.txn-day-head ~ * button, ul button')?.click()"
HOLD="[...document.querySelectorAll('tr')].find(r=>r.textContent.includes('VTI'))?.click()"
# name | web path | web click script | Mac env (several: separated by ;) | Mac section
pages=(
"01-home|/home||-|Home"
"02-accounts|/accounts||-|Accounts"
"03-account-checking|/accounts/demo-checking||MONEYRILL_OPEN_ACCOUNT=demo-checking|Accounts"
"04-account-brokerage|/accounts/demo-broker||MONEYRILL_OPEN_ACCOUNT=demo-broker|Accounts"
"05-investments|/investments||-|Investments"
"06-holding-vti|/investments|$HOLD|MONEYRILL_OPEN_HOLDING=VTI|Investments"
"07-transactions|/transactions||-|Transactions"
"08-transaction-detail|/transactions|$TX|MONEYRILL_OPEN_FIRST_TRANSACTION=true|Transactions"
"09-reports-cash-flow|/reports/cash-flow||MONEYRILL_REPORT_PAGE=Cash flow|Reports"
"10-reports-spending|/reports/spending||MONEYRILL_REPORT_PAGE=Spending|Reports"
"11-reports-income|/reports/income||MONEYRILL_REPORT_PAGE=Income|Reports"
"12-category-history|/reports/category/6?type=expense&via=spending||MONEYRILL_HISTORY=Groceries|Reports"
"13-settings-connections|/settings/connections||MONEYRILL_SETTINGS_PAGE=Connections|Settings"
"14-settings-data|/settings/data||MONEYRILL_SETTINGS_PAGE=Data|Settings"
"15-settings-categories|/settings/categories||MONEYRILL_SETTINGS_PAGE=Categories|Settings"
"16-settings-rules|/settings/rules||MONEYRILL_SETTINGS_PAGE=Rules|Settings"
"17-settings-sync|/settings/sync||MONEYRILL_SETTINGS_PAGE=Sync|Settings"
"18-settings-display|/settings/display||MONEYRILL_SETTINGS_PAGE=Display|Settings"
"19-settings-sign-in|/settings/sign-in||MONEYRILL_SETTINGS_PAGE=Sign-in|Settings"
"20-merchant-history|/reports/merchant/Whole%20Market?type=expense&via=spending||MONEYRILL_MERCHANT=Whole Market|Reports"
"21-signed-out|/||MONEYRILL_SIGNED_OUT=true|Home"
"22-add-transaction|/transactions|[...document.querySelectorAll('button')].find(b=>b.textContent.trim().startsWith('Add transaction'))?.click()|MONEYRILL_OPEN_SHEET=addTransaction|Transactions"
"23-manual-account|/settings/data|[...document.querySelectorAll('button')].find(b=>b.textContent.trim().startsWith('Add manual account'))?.click()|MONEYRILL_OPEN_SHEET=manualAccount;MONEYRILL_SETTINGS_PAGE=Data|Settings"
"24-new-rule|/settings/rules|[...document.querySelectorAll('button')].find(b=>b.textContent.trim().startsWith('Create rule'))?.click()|MONEYRILL_OPEN_SHEET=newRule;MONEYRILL_SETTINGS_PAGE=Rules|Settings"
# The Mac's own pages: a web path of - means there is nothing on the web to compare with.
"25-this-mac-general|-||MONEYRILL_SETTINGS_PAGE=General|Settings"
"26-this-mac-iphone|-||MONEYRILL_SETTINGS_PAGE=iPhone|Settings"
"27-this-mac-backups|-||MONEYRILL_SETTINGS_PAGE=Backups|Settings"
"28-this-mac-move-in|-||MONEYRILL_SETTINGS_PAGE=Move in|Settings"
"29-this-mac-plaid-keys|-||MONEYRILL_OPEN_SHEET=plaidKeys;MONEYRILL_SETTINGS_PAGE=General|Settings"
"30-this-mac-signed-out|-||MONEYRILL_SIGNED_OUT=true;MONEYRILL_OPEN_SHEET=thisMac|Home"
)
for p in "${pages[@]}"; do
  IFS='|' read -r name path js env section <<<"$p"
  jar="$COOKIE"
  # Signed out: a cookie that signs nothing in.
  if [ "$name" = 21-signed-out ]; then jar=$(mktemp); echo "nothing=1" >|"$jar"; fi
  [ -n "${1:-}" ] && [ "$1" != "$name" ] && continue
  [ "$path" = - ] || "$SNAP" "$W$path" "$OUT/$name-web.png" 1500x950 "$jar" 5 "$js" >/dev/null || echo "web failed: $name"
  if [ "$env" = - ]; then "$RENDER" "$section" "$OUT/$name-mac.png" 1500x950 >/dev/null
  else IFS=";" read -ra envs <<<"$env"; env "${envs[@]}" "$RENDER" "$section" "$OUT/$name-mac.png" 1500x950 >/dev/null; fi || echo "mac failed: $name"
  echo "done $name"
done
