package syncer

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/applog"
	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/ledger"
	"github.com/betty1116/moneyrill/src/server/internal/money"
)

const (
	maxSymbols  = 200
	repriceDays = 3
	dayUnix     = 86400
)

var benchmarkSymbols = []string{"SPY", "QQQ"}

const benchmarkProvenance = "yahoo_adjclose"

var symbolRe = regexp.MustCompile(`^[A-Z0-9][A-Z0-9.-]{0,9}$`)

// YahooSymbol is the symbol Yahoo expects for a held ticker (BRK.B is BRK-B); "" for anything that is not a plain ticker.
func YahooSymbol(symbol string) string {
	s := strings.ToUpper(strings.TrimSpace(symbol))
	if !symbolRe.MatchString(s) {
		return ""
	}
	return strings.Replace(s, ".", "-", 1)
}

func exchangeDate(unix float64, gmtoffset float64) string {
	return time.Unix(int64(math.Floor(unix+gmtoffset)), 0).UTC().Format("2006-01-02")
}

type point struct {
	Date  string  `json:"date"`
	Value float64 `json:"-"`
}

// yahooDailySeries: one value per exchange trading day from a Yahoo chart answer (interval=1d), oldest first. series
// picks the values that line up with timestamp (the plain or the adjusted close). Days without a positive value are
// skipped, and of two bars on one day the later wins. The latest day comes from meta.regularMarketPrice on the day of
// meta.regularMarketTime (the regular session's last price), and never replaces a day older than the newest bar.
func yahooDailySeries(body map[string]any, symbol string, series func(result map[string]any) any) ([]point, error) {
	chart, _ := body["chart"].(map[string]any)
	results, _ := chart["result"].([]any)
	var result map[string]any
	if len(results) > 0 {
		result, _ = results[0].(map[string]any)
	}
	if result == nil {
		return nil, fmt.Errorf("No chart data for %s", symbol)
	}
	timestamps, ok1 := result["timestamp"].([]any)
	values, ok2 := series(result).([]any)
	meta, _ := result["meta"].(map[string]any)
	offset, _ := meta["gmtoffset"].(float64)
	if !ok1 || !ok2 {
		return nil, fmt.Errorf("Unexpected chart format for %s", symbol)
	}
	byDate := map[string]float64{}
	for i, t := range timestamps {
		ts, isNum := t.(float64)
		if !isNum || i >= len(values) {
			continue
		}
		if v, isNum := values[i].(float64); isNum && v > 0 {
			byDate[exchangeDate(ts, offset)] = v
		}
	}
	price, okP := meta["regularMarketPrice"].(float64)
	when, okT := meta["regularMarketTime"].(float64)
	if okP && okT && price > 0 {
		d := exchangeDate(when, offset)
		later := true
		for k := range byDate {
			if k > d {
				later = false
			}
		}
		if later {
			byDate[d] = price
		}
	}
	out := make([]point, 0, len(byDate))
	for d, v := range byDate {
		out = append(out, point{d, v})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Date < out[j].Date })
	return out, nil
}

func closeSeries(r map[string]any) any {
	ind, _ := r["indicators"].(map[string]any)
	q, _ := ind["quote"].([]any)
	if len(q) == 0 {
		return nil
	}
	m, _ := q[0].(map[string]any)
	return m["close"]
}

func adjSeries(r map[string]any) any {
	ind, _ := r["indicators"].(map[string]any)
	q, _ := ind["adjclose"].([]any)
	if len(q) == 0 {
		return nil
	}
	m, _ := q[0].(map[string]any)
	return m["adjclose"]
}

func (s *Service) yahoo(ctx context.Context, symbol string, period1 int64) (map[string]any, error) {
	u := fmt.Sprintf("%s/v8/finance/chart/%s?period1=%d&period2=%d&interval=1d", s.YahooURL, url.PathEscape(symbol), period1, time.Now().Unix()+dayUnix)
	req, _ := http.NewRequestWithContext(ctx, "GET", u, nil)
	req.Header.Set("User-Agent", "Mozilla/5.0")
	req.Header.Set("Accept", "application/json")
	res, err := s.HTTP.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode >= 300 {
		return nil, fmt.Errorf("Yahoo returned HTTP %d for %s", res.StatusCode, symbol)
	}
	b, _ := io.ReadAll(io.LimitReader(res.Body, 64<<20))
	var body map[string]any
	if err := json.Unmarshal(b, &body); err != nil {
		return nil, fmt.Errorf("No chart data for %s", symbol)
	}
	return body, nil
}

// Refresh is what a market-data refresh did.
type Refresh struct{ Updated, Failed []string }

// RefreshBenchmarks replaces each symbol's stored history with a fresh download. Adjusted closes are revised back in time
// after every dividend, so the whole series is rewritten, not appended. A failed download keeps the previous rows.
func (s *Service) RefreshBenchmarks(ctx context.Context) Refresh {
	var out Refresh
	for _, symbol := range benchmarkSymbols {
		err := func() error {
			body, err := s.yahoo(ctx, symbol, 0)
			if err != nil {
				return err
			}
			pts, err := yahooDailySeries(body, symbol, adjSeries)
			if err != nil {
				return err
			}
			if len(pts) < 20 {
				return fmt.Errorf("Too little history for %s", symbol)
			}
			rows := make([][]any, len(pts))
			for i, p := range pts {
				rows[i] = []any{symbol, p.Date, money.Level(money.Float(p.Value)), benchmarkProvenance}
			}
			return s.Tx(ctx, func(tx *db.Tx) error {
				if _, err := tx.Exec(ctx, `DELETE FROM benchmark_observations WHERE symbol=$1`, symbol); err != nil {
					return err
				}
				return db.Insert(ctx, tx, "benchmark_observations(symbol,date,level,provenance)", rows)
			})
		}()
		if err != nil {
			out.Failed = append(out.Failed, symbol)
			applog.Warn("benchmarks.refresh_failed", applog.Fields{"symbol": symbol, "code": err.Error()})
			continue
		}
		out.Updated = append(out.Updated, symbol)
	}
	return out
}

// heldSymbols: tickers held in a real account (recent holdings, or typed in by hand). The demo data is never priced
// from the market.
func (s *Service) heldSymbols(ctx context.Context) ([]string, error) {
	rows, err := s.DB.Query(ctx, `SELECT s.symbol FROM holding_snapshots h
         JOIN securities s ON s.id=h.security_id JOIN accounts a ON a.id=h.account_id
         WHERE h.date >= $1 AND a.source <> 'simulated'
       UNION
       SELECT m.symbol FROM manual_holdings m JOIN accounts a ON a.id=m.account_id WHERE a.source <> 'simulated'`, day(14))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	set := map[string]bool{}
	for rows.Next() {
		var sym *string
		if err := rows.Scan(&sym); err != nil {
			return nil, err
		}
		if sym != nil {
			if t := strings.ToUpper(strings.TrimSpace(*sym)); t != "" && YahooSymbol(t) != "" {
				set[t] = true
			}
		}
	}
	out := make([]string, 0, len(set))
	for k := range set {
		out = append(out, k)
	}
	sort.Strings(out)
	if len(out) > maxSymbols {
		out = out[:maxSymbols]
	}
	return out, rows.Err()
}

// RefreshSecurityPrices downloads each held ticker's closes since a week before the first balance and replaces what is
// stored from that day. A ticker Yahoo does not know, or a failed download, keeps its stored rows and never fails the
// sync: the holding then shows the price the bank (or you) supplied.
func (s *Service) RefreshSecurityPrices(ctx context.Context) Refresh {
	var out Refresh
	var first *string
	_ = s.DB.QueryRow(ctx, `SELECT CAST(min(date) AS text) FROM balance_snapshots`).Scan(&first)
	from := time.Now().UTC().Add(-365 * 24 * time.Hour)
	if first != nil {
		from, _ = time.Parse("2006-01-02", *first)
	}
	from = from.AddDate(0, 0, -7)
	fromDate := from.Format("2006-01-02")
	held, err := s.heldSymbols(ctx)
	if err != nil {
		return out
	}
	for _, sym := range held {
		err := func() error {
			body, err := s.yahoo(ctx, YahooSymbol(sym), from.Unix())
			if err != nil {
				return err
			}
			pts, err := yahooDailySeries(body, sym, closeSeries)
			if err != nil {
				return err
			}
			if len(pts) == 0 {
				return fmt.Errorf("No closes for %s", sym)
			}
			var rows [][]any
			for _, p := range pts {
				if p.Date >= fromDate {
					rows = append(rows, []any{sym, p.Date, money.Amount(money.Float(p.Value))})
				}
			}
			return s.Tx(ctx, func(tx *db.Tx) error {
				if _, err := tx.Exec(ctx, `DELETE FROM security_prices WHERE symbol=$1 AND date >= $2`, sym, fromDate); err != nil {
					return err
				}
				return db.Insert(ctx, tx, "security_prices(symbol,date,close)", rows)
			})
		}()
		if err != nil {
			out.Failed = append(out.Failed, sym)
			applog.Warn("prices.refresh_failed", applog.Fields{"symbol": sym, "code": err.Error()})
			continue
		}
		out.Updated = append(out.Updated, sym)
	}
	return out
}

// ApplyHoldingPrices re-values the recent balances (today and the repriceDays before) of each real investment account
// at the closes: the bank's balance + shares x (close - the bank's price) over that day's holdings, at the latest close
// on or before that day. A close more than 2x or less than half the bank's price is ignored, and so is one more than a
// week older than the day. Starting from the bank's own balance each time (current_balance - holdings_adjustment)
// makes it safe to run again. Returns the number of accounts adjusted.
func (s *Service) ApplyHoldingPrices(ctx context.Context) int {
	n := 0
	err := s.Tx(ctx, func(tx *db.Tx) error {
		closes, err := recentCloses(ctx, tx)
		if err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `SELECT b.id,b.account_id,CAST(b.date AS text),CAST(b.current_balance AS text),CAST(b.holdings_adjustment AS text),
           CAST(h.quantity AS text),CAST(h.price AS text),s.symbol
         FROM accounts a
         JOIN balance_snapshots b ON b.account_id=a.id AND b.date BETWEEN $1 AND $2
         JOIN holding_snapshots h ON h.account_id=a.id AND h.date=b.date
         JOIN securities s ON s.id=h.security_id
         WHERE a.source='plaid_production' AND a.kind='investment' AND a.currency='USD' AND b.current_balance IS NOT NULL
           AND h.quantity IS NOT NULL AND h.price IS NOT NULL AND s.symbol IS NOT NULL
         ORDER BY b.id`, day(repriceDays), day(0))
		if err != nil {
			return err
		}
		type balance struct {
			id          int64
			bank, delta money.Dec // the bank's own balance, and what the closes change
		}
		var changed []balance
		accounts := map[string]bool{}
		for rows.Next() {
			var id int64
			var account, date, symbol string
			var current, adjustment, quantity, price money.Dec
			if err := rows.Scan(&id, &account, &date, &current, &adjustment, &quantity, &price, &symbol); err != nil {
				rows.Close()
				return err
			}
			c, ok := closes.at(strings.ToUpper(strings.TrimSpace(symbol)), date)
			if !ok || !price.IsPositive() || c.Mul(two).LessThan(price) || c.GreaterThan(price.Mul(two)) {
				continue
			}
			if len(changed) == 0 || changed[len(changed)-1].id != id {
				changed = append(changed, balance{id: id, bank: current.Sub(adjustment)})
			}
			b := &changed[len(changed)-1]
			b.delta = b.delta.Add(quantity.Mul(c.Sub(price)))
			accounts[account] = true
		}
		rows.Close()
		if rows.Err() != nil {
			return rows.Err()
		}
		for _, b := range changed {
			if _, err := tx.Exec(ctx, `UPDATE balance_snapshots SET current_balance=$1,holdings_adjustment=$2 WHERE id=$3`,
				money.Amount(b.bank.Add(b.delta)), money.Amount(b.delta), b.id); err != nil {
				return err
			}
		}
		n = len(accounts)
		if n > 0 {
			return ledger.Recompute(ctx, tx)
		}
		return nil
	})
	if err != nil {
		applog.Warn("prices.holdings_apply_failed", applog.Fields{"code": err.Error()})
		return 0
	}
	if n > 0 {
		applog.Info("prices.holdings_applied", applog.Fields{"accounts": n})
	}
	return n
}

var two = money.Float(2)

type dayClose struct {
	date  string
	close money.Dec
}

// closesBySymbol holds each symbol's closes, oldest first.
type closesBySymbol map[string][]dayClose

// recentCloses are the closes ApplyHoldingPrices may use: up to a week before the first day it re-values.
func recentCloses(ctx context.Context, tx *db.Tx) (closesBySymbol, error) {
	rows, err := tx.Query(ctx, `SELECT symbol,CAST(date AS text),CAST(close AS text) FROM security_prices WHERE date BETWEEN $1 AND $2 ORDER BY symbol,date`,
		day(repriceDays+7), day(0))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := closesBySymbol{}
	for rows.Next() {
		var symbol string
		var c dayClose
		if err := rows.Scan(&symbol, &c.date, &c.close); err != nil {
			return nil, err
		}
		out[symbol] = append(out[symbol], c)
	}
	return out, rows.Err()
}

// at is the latest close on date or in the week before it.
func (c closesBySymbol) at(symbol, date string) (money.Dec, bool) {
	d, err := time.Parse(time.DateOnly, date)
	if err != nil {
		return money.Dec{}, false
	}
	oldest := d.AddDate(0, 0, -7).Format(time.DateOnly)
	days := c[symbol]
	for i := len(days) - 1; i >= 0; i-- {
		if days[i].date <= date {
			return days[i].close, days[i].date >= oldest
		}
	}
	return money.Dec{}, false
}
