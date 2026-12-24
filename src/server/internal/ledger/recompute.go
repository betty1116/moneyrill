// Package ledger holds the database steps several write routes share.
package ledger

import (
	"context"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/money"
)

// Recompute rebuilds daily_net_worth from the balance snapshots, one rebuild at
// a time.
func Recompute(ctx context.Context, tx *db.Tx) error {
	if err := tx.Lock(ctx, db.LockRecompute); err != nil {
		return err
	}
	days, err := liveTotals(ctx, tx)
	if err != nil {
		return err
	}
	days, err = withImported(ctx, tx, days)
	if err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `DELETE FROM daily_net_worth`); err != nil {
		return err
	}
	rows := make([][]any, len(days))
	for i, d := range days {
		rows[i] = []any{d.date, money.Amount(d.assets), money.Amount(d.liabilities), money.Amount(d.netWorth), d.missing}
	}
	return db.Insert(ctx, tx, "daily_net_worth(date,assets,liabilities,net_worth,missing_accounts)", rows)
}

type day struct {
	date                          string
	assets, liabilities, netWorth money.Dec
	missing                       int
}

// liveTotals adds up, for every day with a balance, the latest balance of each included account up to that day.
// An account without a known balance, or in another currency than USD, counts as missing.
func liveTotals(ctx context.Context, tx *db.Tx) ([]day, error) {
	rows, err := tx.Query(ctx, `SELECT CAST(b.date AS text),a.id,a.included,a.kind,a.currency,CAST(b.current_balance AS text)
 FROM balance_snapshots b JOIN accounts a ON a.id=b.account_id ORDER BY b.date`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	type balance struct {
		debt, known bool
		amount      money.Dec
	}
	latest := map[string]balance{}
	var days []day
	total := func(date string) {
		if len(latest) == 0 {
			return // so far only accounts that do not count
		}
		d := day{date: date}
		for _, b := range latest {
			switch {
			case !b.known:
				d.missing++
			case b.debt:
				d.liabilities = d.liabilities.Add(b.amount)
			default:
				d.assets = d.assets.Add(b.amount)
			}
		}
		d.netWorth = d.assets.Sub(d.liabilities)
		days = append(days, d)
	}
	current := ""
	for rows.Next() {
		var date, id, kind, currency string
		var included bool
		var amount *string
		if err := rows.Scan(&date, &id, &included, &kind, &currency, &amount); err != nil {
			return nil, err
		}
		if date != current && current != "" {
			total(current)
		}
		current = date
		if !included {
			continue
		}
		b := balance{debt: kind == "credit" || kind == "loan", known: amount != nil && currency == "USD"}
		if b.known {
			if b.amount, err = money.Parse(*amount); err != nil {
				return nil, err
			}
		}
		latest[id] = b
	}
	if current != "" {
		total(current)
	}
	return days, rows.Err()
}

// withImported puts imported totals in the place of the live ones until every included account has a live (not
// imported) balance; from that day on the live totals are authoritative.
func withImported(ctx context.Context, tx *db.Tx, days []day) ([]day, error) {
	var cutover *string // no live balance at all: every imported total counts
	if err := tx.QueryRow(ctx, `SELECT CAST(max(first_live) AS text) FROM (SELECT min(s.date) AS first_live
  FROM balance_snapshots s JOIN accounts a ON a.id=s.account_id
  WHERE a.included AND s.provenance<>'imported' GROUP BY s.account_id) f`).Scan(&cutover); err != nil {
		return nil, err
	}
	rows, err := tx.Query(ctx, `SELECT CAST(date AS text),CAST(assets AS text),CAST(liabilities AS text),CAST(net_worth AS text) FROM imported_net_worth`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	at := map[string]int{}
	for i, d := range days {
		at[d.date] = i
	}
	for rows.Next() {
		var d day
		var s [3]string
		if err := rows.Scan(&d.date, &s[0], &s[1], &s[2]); err != nil {
			return nil, err
		}
		if cutover != nil && d.date >= *cutover {
			continue
		}
		for i, to := range []*money.Dec{&d.assets, &d.liabilities, &d.netWorth} {
			if *to, err = money.Parse(s[i]); err != nil {
				return nil, err
			}
		}
		if i, ok := at[d.date]; ok {
			days[i] = d
		} else {
			days = append(days, d)
		}
	}
	return days, rows.Err()
}
