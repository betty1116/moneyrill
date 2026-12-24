#!/usr/bin/env python3
"""Save one response per endpoint from the demo server as test data (made-up data only). Standard library only.

Usage (from the repository root):  ./src/app/scripts/demo-server.sh reset && python3 src/app/scripts/samples.py
"""
import datetime
import http.cookiejar
import json
import pathlib
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[3]
TARGET = ROOT / "src/app/MoneyrillKit/Tests/MoneyrillKitTests/TestData/samples"
BASE = "http://127.0.0.1:3012/api/"  # the demo server only: never staging or production
DAYS = 60

opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))


def call(path, body=None):
    request = urllib.request.Request(
        BASE + path,
        data=None if body is None else json.dumps(body).encode(),
        headers={} if body is None else {"Content-Type": "application/json"},
    )
    with opener.open(request, timeout=30) as response:
        return json.load(response)


def save(name, value):
    (TARGET / f"{name}.json").write_text(json.dumps(value, indent=1, ensure_ascii=False) + "\n")
    print(f"wrote {name}.json")


def recent(rows):
    newest = max(row["date"] for row in rows)
    first = (datetime.date.fromisoformat(newest) - datetime.timedelta(days=DAYS)).isoformat()
    return [row for row in rows if row["date"] >= first]


def main():
    passphrase = (ROOT / "src/app/.demo/passphrase").read_text()
    call("auth/login", {"passphrase": passphrase})
    today = datetime.datetime.now(datetime.timezone.utc).date().isoformat()

    categories = call("categories")
    if not call("rules")["rules"]:
        coffee = next(c["id"] for c in categories["categories"] if c["key"] == "coffee_shops")
        call("rules", {"conditions": {"merchant": {"op": "contains", "values": ["Morning"]}},
                       "category_id": coffee, "apply": False})
        call("transactions", {"account_id": "demo-checking", "date": today, "amount": "12.34",
                              "direction": "out", "name": "Sample entry", "notes": "made up"})

    everything, cursor = [], None
    while True:
        page = call("transactions?limit=500" + (f"&cursor={cursor}" if cursor else ""))
        everything += page["transactions"]
        cursor = page["nextCursor"]
        if not cursor:
            break

    def some(match, count):
        return [t for t in everything if match(t)][:count]

    picked = some(lambda t: t["pending"], 2) + some(lambda t: t["splits"], 1) \
        + some(lambda t: t["activity"] == "investment", 3) + some(lambda t: t["source"] == "manual", 1) \
        + some(lambda t: not t["pending"] and not t["splits"] and t["activity"] == "bank", 6)
    unique = list({t["id"]: t for t in picked}.values())

    overview = call("overview")
    for key in ("balances", "holdings", "benchmarks"):
        overview[key] = recent(overview[key])
    flows = call("investments/cash-flows")
    flows["flows"] = recent(flows["flows"])

    TARGET.mkdir(parents=True, exist_ok=True)
    save("health", call("health"))
    save("auth-status", call("auth/status"))
    save("overview", overview)
    save("transactions", {"transactions": unique, "nextCursor": None})
    save("transactions-page", call("transactions?limit=2"))
    save("categories", call("categories"))
    save("rules", call("rules"))
    save("report-cash-flow", call(f"reports/cash-flow?today={today}&interval=quarter"))
    save("report-categories", call("reports/categories?type=expense"))
    save("cash-flows", flows)
    save("sync-schedule", call("sync/schedule"))


if __name__ == "__main__":
    main()
