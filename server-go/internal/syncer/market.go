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

	"github.com/jackc/pgx/v5"

	"github.com/betty1116/moneyrill/server-go/internal/applog"
	"github.com/betty1116/moneyrill/server-go/internal/ledger"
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
			rows := make([]map[string]any, len(pts))
			for i, p := range pts {
				rows[i] = map[string]any{"date": p.Date, "level": p.Value}
			}
			j, _ := json.Marshal(rows)
			return s.Tx(ctx, func(tx pgx.Tx) error {
				if _, err := tx.Exec(ctx, `DELETE FROM benchmark_observations WHERE symbol=$1`, symbol); err != nil {
					return err
				}
				_, err := tx.Exec(ctx, `INSERT INTO benchmark_observations(symbol,date,level,provenance) SELECT $1,date,level,$2 FROM jsonb_to_recordset($3::jsonb) AS x(date date,level numeric)`,
					symbol, benchmarkProvenance, string(j))
				return err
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
         WHERE h.date >= CURRENT_DATE - 14 AND a.source <> 'simulated'
       UNION
       SELECT m.symbol FROM manual_holdings m JOIN accounts a ON a.id=m.account_id WHERE a.source <> 'simulated'`)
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
	_ = s.DB.QueryRow(ctx, `SELECT min(date)::text AS d FROM balance_snapshots`).Scan(&first)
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
			rows := []map[string]any{}
			for _, p := range pts {
				if p.Date >= fromDate {
					rows = append(rows, map[string]any{"date": p.Date, "close": p.Value})
				}
			}
			j, _ := json.Marshal(rows)
			return s.Tx(ctx, func(tx pgx.Tx) error {
				if _, err := tx.Exec(ctx, `DELETE FROM security_prices WHERE symbol=$1 AND date >= $2`, sym, fromDate); err != nil {
					return err
				}
				_, err := tx.Exec(ctx, `INSERT INTO security_prices(symbol,date,close) SELECT $1,date,close FROM jsonb_to_recordset($2::jsonb) AS x(date date,close numeric) ON CONFLICT DO NOTHING`, sym, string(j))
				return err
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
	err := s.Tx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, fmt.Sprintf(`WITH adj AS (
         SELECT b.account_id, b.date, SUM(h.quantity*(p.close - h.price)) AS delta
         FROM accounts a
         JOIN balance_snapshots b ON b.account_id=a.id AND b.date BETWEEN CURRENT_DATE-%d AND CURRENT_DATE
         JOIN holding_snapshots h ON h.account_id=a.id AND h.date=b.date
         JOIN securities s ON s.id=h.security_id
         JOIN LATERAL (SELECT close FROM security_prices
                       WHERE symbol=upper(trim(s.symbol)) AND date BETWEEN b.date-7 AND b.date
                       ORDER BY date DESC LIMIT 1) p ON true
         WHERE a.source='plaid_production' AND a.kind='investment' AND a.currency='USD'
           AND h.quantity IS NOT NULL AND h.price > 0 AND p.close BETWEEN h.price*0.5 AND h.price*2
         GROUP BY b.account_id, b.date)
       UPDATE balance_snapshots b
       SET current_balance = b.current_balance - b.holdings_adjustment + adj.delta, holdings_adjustment = adj.delta
       FROM adj WHERE b.account_id=adj.account_id AND b.date=adj.date AND b.current_balance IS NOT NULL
       RETURNING b.account_id`, repriceDays))
		if err != nil {
			return err
		}
		accounts := map[string]bool{}
		for rows.Next() {
			var id string
			if err := rows.Scan(&id); err != nil {
				return err
			}
			accounts[id] = true
		}
		rows.Close()
		if rows.Err() != nil {
			return rows.Err()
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
