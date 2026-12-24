// Package seed makes the made-up demo data of staging and the Mac app's demo mode: six simulated accounts with 550
// days of balances and holdings, 90 days of transactions, 22 months of report history and three months of brokerage
// activity. It is deterministic (the only inputs are today's date and two fixed
// pseudo-random seeds) and never runs in production. Each part runs once, recorded in the settings table.
package seed

import (
	"context"
	"fmt"
	"math"
	"math/big"
	"time"

	"github.com/betty1116/moneyrill/src/server/internal/db"
	"github.com/betty1116/moneyrill/src/server/internal/ledger"
	"github.com/betty1116/moneyrill/src/server/internal/money"
)

// toFixed is JavaScript's Number.prototype.toFixed: exact decimal value, ties away from zero (strconv rounds ties to even).
func toFixed(v float64, digits int) string {
	neg := v < 0
	if neg {
		v = -v
	}
	r := new(big.Rat).SetFloat64(v)
	scale := new(big.Int).Exp(big.NewInt(10), big.NewInt(int64(digits)), nil)
	r.Mul(r, new(big.Rat).SetInt(scale))
	r.Add(r, big.NewRat(1, 2))
	n := new(big.Int).Div(r.Num(), r.Denom()) // floor, r is positive
	s := n.String()
	if digits > 0 {
		for len(s) <= digits {
			s = "0" + s
		}
		s = s[:len(s)-digits] + "." + s[len(s)-digits:]
	}
	if neg {
		s = "-" + s
	}
	return s
}

// fixed is the exact decimal toFixed prints.
func fixed(v float64, digits int) money.Dec {
	d, _ := money.Parse(toFixed(v, digits)) // always a number
	return d
}

func cents(v float64) money.Dec { return fixed(v, 2) }

// jsRound is Math.round: half rounds toward +infinity.
func jsRound(x float64) float64 { return math.Floor(x + 0.5) }

// lcg is the demo generators' `seed = (seed*1103515245 + 12345) % 2147483648` done in float64 as JavaScript does
// (the product passes 2^53, so it is rounded: the same rounding is needed to get the same numbers).
type lcg struct{ seed float64 }

func (g *lcg) next() float64 {
	// float64(...) stops the compiler fusing the multiply and the add (arm64 does), which JavaScript never does.
	g.seed = math.Mod(float64(g.seed*1103515245)+12345, 2147483648)
	return g.seed / 2147483648
}

func day(t time.Time) string { return t.UTC().Format("2006-01-02") }

// Run does every seed that has not run yet. A no-op when the database already has them.
func Run(ctx context.Context, d *db.DB, now time.Time) error {
	for _, step := range []func(context.Context, *db.Tx, time.Time) error{accounts, transactions, reportHistory, investmentActivity} {
		err := d.Tx(ctx, func(tx *db.Tx) error {
			if err := tx.Lock(ctx, db.LockSeed); err != nil {
				return err
			}
			return step(ctx, tx, now)
		})
		if err != nil {
			return err
		}
	}
	return nil
}

func exists(ctx context.Context, tx *db.Tx, sql string) bool {
	var one int
	return tx.QueryRow(ctx, sql).Scan(&one) == nil
}

type demoAccount struct {
	id, name, institution, kind, mask string
	end                               float64
}

type demoSecurity struct {
	id, symbol, name, class string
	price                   float64
}

var demoAccounts = []demoAccount{
	{"demo-broker", "Individual brokerage", "Sandbox Investments", "investment", "1842", 182400},
	{"demo-ira", "Roth IRA", "Sandbox Investments", "investment", "5208", 86420},
	{"demo-checking", "Everyday checking", "Sandbox Bank", "cash", "1038", 12840},
	{"demo-savings", "High-yield savings", "Sandbox Bank", "cash", "6021", 24600},
	{"demo-card", "Travel rewards", "Sandbox Card", "credit", "4026", 2185.4},
	{"demo-card2", "Everyday card", "Sandbox Card", "credit", "7204", 684.2},
}

var demoSecurities = []demoSecurity{
	{"vti", "VTI", "Total US stock market", "US equities", 286.42},
	{"vxus", "VXUS", "International stock market", "International equities", 63.82},
	{"bnd", "BND", "US bond market", "Bonds", 73.14},
	{"aapl", "AAPL", "Apple Inc.", "US equities", 224.7},
	{"msft", "MSFT", "Microsoft Corp.", "US equities", 432.15},
	{"cash", "CASH", "Brokerage cash", "Cash", 1},
}

// accounts is seed(): the demo accounts and securities with 550 days of balances, holdings and benchmark levels.
func accounts(ctx context.Context, tx *db.Tx, now time.Time) error {
	if exists(ctx, tx, "SELECT 1 FROM settings WHERE key='seeded'") {
		return nil
	}
	for _, a := range demoAccounts {
		if _, err := tx.Exec(ctx, `INSERT INTO accounts(id,name,institution,kind,mask,source,last_synced) VALUES($1,$2,$3,$4,$5,'simulated',now())`, a.id, a.name, a.institution, a.kind, a.mask); err != nil {
			return err
		}
	}
	for _, sec := range demoSecurities {
		if _, err := tx.Exec(ctx, `INSERT INTO securities(id,symbol,name,asset_class) VALUES($1,$2,$3,$4)`, sec.id, sec.symbol, sec.name, sec.class); err != nil {
			return err
		}
	}
	today := time.Date(now.UTC().Year(), now.UTC().Month(), now.UTC().Day(), 12, 0, 0, 0, time.UTC)
	const n = 550
	var balances, holdings, benches [][]any
	for i := 0; i <= n; i++ {
		d := day(today.AddDate(0, 0, -n+i))
		fi, fn := float64(i), float64(n)
		t := fi / fn
		for k, a := range demoAccounts {
			var factor float64
			switch a.kind {
			case "investment":
				factor = (0.78 + 0.22*t + 0.021*math.Sin(fi/18) + 0.008*math.Cos(fi/7)) / (1 + 0.021*math.Sin(fn/18) + 0.008*math.Cos(fn/7))
			case "cash":
				factor = (0.83 + 0.17*t + 0.035*math.Sin(fi/27+float64(k))) / (1 + 0.035*math.Sin(fn/27+float64(k)))
			default:
				factor = (0.7 + (0.6*float64((i+k*8)%30))/30) / (0.7 + (0.6*float64((n+k*8)%30))/30)
			}
			value := a.end * factor
			balances = append(balances, []any{a.id, d, money.Amount(cents(value)), "simulated"})
			if a.kind == "investment" {
				weights := []float64{0.54, 0.24, 0.17, 0, 0, 0.05}
				if k == 0 {
					weights = []float64{0.43, 0.18, 0.12, 0.1, 0.12, 0.05}
				}
				for j, sec := range demoSecurities {
					if weights[j] == 0 {
						continue
					}
					f := factor
					if j == 5 {
						f = 1
					}
					price := sec.price * f
					v := value * weights[j]
					cost := v / (1 + 0.15*t)
					if j == 5 {
						cost = v
					}
					holdings = append(holdings, []any{a.id, sec.id, d, money.Quantity(fixed(v/price, 8)), money.Amount(fixed(price, 6)), money.Amount(cents(v)), money.Amount(cents(cost)), "simulated"})
				}
			}
		}
		for j, symbol := range []string{"US large cap", "US total market", "US bonds"} {
			slope, wave := 0.18, 0.023
			if j == 2 {
				slope, wave = 0.04, 0.005
			}
			benches = append(benches, []any{symbol, d, money.Level(fixed(100*(1+slope*t+wave*math.Sin(fi/float64(20+j*5))), 8)), "simulated"})
		}
	}
	if err := db.Insert(ctx, tx, "balance_snapshots(account_id,date,current_balance,provenance)", balances); err != nil {
		return err
	}
	if err := db.Insert(ctx, tx, "holding_snapshots(account_id,security_id,date,quantity,price,value,cost_basis,provenance)", holdings); err != nil {
		return err
	}
	if err := db.Insert(ctx, tx, "benchmark_observations(symbol,date,level,provenance)", benches); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `INSERT INTO settings VALUES('seeded','true')`); err != nil {
		return err
	}
	return ledger.Recompute(ctx, tx)
}

// demoTx is one made-up transaction. Amounts follow the provider sign: positive = money out.
type demoTx struct {
	ID       string
	Account  string
	Date     string
	Amount   float64
	Name     string
	Merchant *string
	Pending  bool
	PC       *string
	PD       *string
	Key      string
}

func sp(s string) *string { return &s }

// transactions is seedTransactions(): about 120 rows over the last 90 days, once.
func transactions(ctx context.Context, tx *db.Tx, now time.Time) error {
	if exists(ctx, tx, "SELECT 1 FROM settings WHERE key='seeded_transactions'") || !exists(ctx, tx, "SELECT 1 FROM accounts WHERE id='demo-checking'") {
		return nil
	}
	if err := insertTransactions(ctx, tx, demoTransactions(now)); err != nil {
		return err
	}
	_, err := tx.Exec(ctx, `INSERT INTO settings VALUES('seeded_transactions','true')`)
	return err
}

func insertTransactions(ctx context.Context, tx *db.Tx, rows []demoTx) error {
	out := make([][]any, len(rows))
	for i, r := range rows {
		out[i] = []any{r.ID, r.Account, "plaid", r.Date, money.Amount(money.Float(r.Amount)), r.Name, r.Merchant, r.Pending, r.PC, r.PD, r.Key, "simulated"}
	}
	return db.Insert(ctx, tx, "transactions(id,account_id,source,date,amount,name,merchant_name,pending,provider_category,provider_category_detailed,auto_category_key,provenance)", out)
}

func demoTransactions(now time.Time) []demoTx {
	today := time.Date(now.UTC().Year(), now.UTC().Month(), now.UTC().Day(), 12, 0, 0, 0, time.UTC)
	var out []demoTx
	n := 0
	add := func(back int, account string, amount float64, name string, merchant *string, key, pc, pd string, pending ...bool) {
		n++
		out = append(out, demoTx{fmt.Sprintf("demo-txn-%03d", n), account, day(today.AddDate(0, 0, -back)), amount, name, merchant, len(pending) > 0 && pending[0], sp(pc), sp(pd), key})
	}
	g := &lcg{seed: 7}
	money := func(v float64) float64 { return jsRound(v*100) / 100 }
	for m := 0; m < 3; m++ {
		o := m * 30
		add(o+28, "demo-checking", -3200, "ACME PAYROLL", sp("Acme Corp"), "paychecks", "INCOME", "INCOME_WAGES")
		add(o+14, "demo-checking", -3200, "ACME PAYROLL", sp("Acme Corp"), "paychecks", "INCOME", "INCOME_WAGES")
		add(o+26, "demo-checking", 1850, "ZELLE PAYMENT TO LANDLORD", nil, "rent", "RENT_AND_UTILITIES", "RENT_AND_UTILITIES_RENT")
		add(o+20, "demo-checking", 96.4, "CITY POWER AND LIGHT", sp("City Power"), "utilities", "RENT_AND_UTILITIES", "RENT_AND_UTILITIES_GAS_AND_ELECTRICITY")
		add(o+12, "demo-checking", 640, "CARD AUTOPAY PAYMENT", nil, "credit_card_payment", "LOAN_PAYMENTS", "LOAN_PAYMENTS_CREDIT_CARD_PAYMENT")
		add(o+12, "demo-card", -640, "AUTOMATIC PAYMENT - THANK", nil, "credit_card_payment", "INCOME", "INCOME_SALARY")
		add(o+10, "demo-savings", -0.34, "Monthly Interest Paid", nil, "interest", "INCOME", "INCOME_INTEREST_EARNED")
		add(o+9, "demo-card2", 12.99, "STREAMING SERVICE", sp("Streamflix"), "entertainment", "ENTERTAINMENT", "ENTERTAINMENT_TV_AND_MOVIES")
		add(o+6, "demo-card2", 47, "HEARTHSIDE INSURANCE", sp("Hearthside Insurance"), "insurance", "GENERAL_SERVICES", "GENERAL_SERVICES_INSURANCE")
		for i := 0; i < 4; i++ {
			add(o+i*7+2, "demo-card", money(55+g.next()*90), fmt.Sprintf("WHOLE MARKET #%d", 100+i), sp("Whole Market"), "groceries", "FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES")
		}
		for r := 0; r < 4; r++ {
			add(o+r*6+3, "demo-card", money(12+g.next()*48), "THE CORNER BISTRO", sp("The Corner Bistro"), "restaurants", "FOOD_AND_DRINK", "FOOD_AND_DRINK_RESTAURANT")
		}
		for c := 0; c < 12; c++ {
			add(o+c*2+1, "demo-card2", money(3.5+g.next()*4), "MORNING ROAST COFFEE", sp("Morning Roast"), "coffee_shops", "FOOD_AND_DRINK", "FOOD_AND_DRINK_COFFEE")
		}
		for s := 0; s < 2; s++ {
			add(o+s*11+5, "demo-card2", money(15+g.next()*120), "ONLINE MARKETPLACE", sp("Online Marketplace"), "shopping", "GENERAL_MERCHANDISE", "GENERAL_MERCHANDISE_ONLINE_MARKETPLACES")
		}
		add(o+8, "demo-card", 38.2, "FUEL STATION 22", sp("Fuel Station"), "gas_ev", "TRANSPORTATION", "TRANSPORTATION_GAS")
		add(o+4, "demo-card", -24.5, "RETURN - SHOE STORE", sp("Shoe Store"), "shopping", "GENERAL_MERCHANDISE", "GENERAL_MERCHANDISE_CLOTHING_AND_ACCESSORIES")
		add(o+17, "demo-checking", 500, "TRANSFER TO SAVINGS", nil, "transfer", "TRANSFER_OUT", "TRANSFER_OUT_SAVINGS")
		add(o+17, "demo-savings", -500, "TRANSFER FROM CHECKING", nil, "transfer", "TRANSFER_IN", "TRANSFER_IN_SAVINGS")
	}
	add(0, "demo-card", 64.1, "WHOLE MARKET #104", sp("Whole Market"), "groceries", "FOOD_AND_DRINK", "FOOD_AND_DRINK_GROCERIES", true)
	add(0, "demo-card2", 21.75, "THE CORNER BISTRO", sp("The Corner Bistro"), "restaurants", "FOOD_AND_DRINK", "FOOD_AND_DRINK_RESTAURANT", true)
	return out
}

type demoSplit struct {
	Txn    string
	Amount float64
	Key    string
	Notes  string
	Ord    int
	Date   *string
}

// reportHistory is seedReportHistory(): 22 months of history before the 90-day rows, once.
func reportHistory(ctx context.Context, tx *db.Tx, now time.Time) error {
	if exists(ctx, tx, "SELECT 1 FROM settings WHERE key='seeded_report_history'") || !exists(ctx, tx, "SELECT 1 FROM accounts WHERE id='demo-checking'") {
		return nil
	}
	rows, splits := demoHistory(now)
	if err := insertTransactions(ctx, tx, rows); err != nil {
		return err
	}
	for _, p := range splits {
		if _, err := tx.Exec(ctx, `INSERT INTO transaction_splits(transaction_id,amount,category_id,notes,sort_order,date)
       SELECT $1,$2,id,$3,$4,$5 FROM categories WHERE key=$6`, p.Txn, money.Amount(money.Float(p.Amount)), p.Notes, p.Ord, p.Date, p.Key); err != nil {
			return err
		}
	}
	_, err := tx.Exec(ctx, `INSERT INTO settings VALUES('seeded_report_history','true')`)
	return err
}

// demoHistory is about 22 months of made-up monthly activity ending four months before today. Provider categories map
// to the intended category; amounts follow the provider sign (positive = money out).
func demoHistory(now time.Time) ([]demoTx, []demoSplit) {
	t := now.UTC()
	var rows []demoTx
	var splits []demoSplit
	n := 0
	g := &lcg{seed: 11}
	money := func(v float64) float64 { return jsRound(v*100) / 100 }
	for i := 25; i >= 4; i-- {
		total := t.Year()*12 + int(t.Month()) - 1 - i
		y := total / 12
		m := total%12 + 1
		next := fmt.Sprintf("%d-%02d", y, m+1)
		if m == 12 {
			next = fmt.Sprintf("%d-01", y+1)
		}
		add := func(d int, account string, amount float64, name string, merchant *string, key string, pc, pd *string) string {
			n++
			id := fmt.Sprintf("demo-hist-%04d", n)
			rows = append(rows, demoTx{ID: id, Account: account, Date: fmt.Sprintf("%d-%02d-%02d", y, m, d), Amount: amount, Name: name, Merchant: merchant, PC: pc, PD: pd, Key: key})
			return id
		}
		pay := float64(3000 + (25-i)*10)
		for _, d := range []int{1, 15} {
			add(d, "demo-checking", -pay, "ACME PAYROLL", sp("Acme Corp"), "paychecks", sp("INCOME"), sp("INCOME_WAGES"))
		}
		rent := 1850.0
		if i > 12 {
			rent = 1750
		}
		add(3, "demo-checking", rent, "ZELLE PAYMENT TO LANDLORD", nil, "rent", sp("RENT_AND_UTILITIES"), sp("RENT_AND_UTILITIES_RENT"))
		add(9, "demo-checking", money(80+g.next()*40), "CITY POWER AND LIGHT", sp("City Power"), "utilities", sp("RENT_AND_UTILITIES"), sp("RENT_AND_UTILITIES_GAS_AND_ELECTRICITY"))
		add(10, "demo-savings", -money(0.2+g.next()), "Monthly Interest Paid", nil, "interest", sp("INCOME"), sp("INCOME_INTEREST_EARNED"))
		for k := 0; k < 4; k++ {
			add(2+k*7, "demo-card", money(55+g.next()*90), fmt.Sprintf("WHOLE MARKET #%d", 100+k), sp("Whole Market"), "groceries", sp("FOOD_AND_DRINK"), sp("FOOD_AND_DRINK_GROCERIES"))
		}
		for r := 0; r < 4; r++ {
			add(3+r*6, "demo-card", money(12+g.next()*48), "THE CORNER BISTRO", sp("The Corner Bistro"), "restaurants", sp("FOOD_AND_DRINK"), sp("FOOD_AND_DRINK_RESTAURANT"))
		}
		for c := 0; c < 6; c++ {
			add(1+c*4, "demo-card2", money(3.5+g.next()*4), "MORNING ROAST COFFEE", sp("Morning Roast"), "coffee_shops", sp("FOOD_AND_DRINK"), sp("FOOD_AND_DRINK_COFFEE"))
		}
		for s := 0; s < 2; s++ {
			add(5+s*11, "demo-card2", money(15+g.next()*120), "ONLINE MARKETPLACE", sp("Online Marketplace"), "shopping", sp("GENERAL_MERCHANDISE"), sp("GENERAL_MERCHANDISE_ONLINE_MARKETPLACES"))
		}
		add(9, "demo-card2", 12.99, "STREAMING SERVICE", sp("Streamflix"), "entertainment", sp("ENTERTAINMENT"), sp("ENTERTAINMENT_TV_AND_MOVIES"))
		add(6, "demo-card2", 47, "HEARTHSIDE INSURANCE", sp("Hearthside Insurance"), "insurance", sp("GENERAL_SERVICES"), sp("GENERAL_SERVICES_INSURANCE"))
		// Transfers: neither income nor spending.
		add(12, "demo-checking", 640, "CARD AUTOPAY PAYMENT", nil, "credit_card_payment", sp("LOAN_PAYMENTS"), sp("LOAN_PAYMENTS_CREDIT_CARD_PAYMENT"))
		add(12, "demo-card", -640, "AUTOMATIC PAYMENT - THANK", nil, "credit_card_payment", sp("INCOME"), sp("INCOME_SALARY"))
		add(17, "demo-checking", 500, "TRANSFER TO SAVINGS", nil, "transfer", sp("TRANSFER_OUT"), sp("TRANSFER_OUT_SAVINGS"))
		add(17, "demo-savings", -500, "TRANSFER FROM CHECKING", nil, "transfer", sp("TRANSFER_IN"), sp("TRANSFER_IN_SAVINGS"))
		if i%3 == 0 {
			add(20, "demo-checking", -2500, "STOCK VEST PROCEEDS", nil, "other_income", sp("INCOME"), sp("INCOME_OTHER_INCOME"))
		}
		if i%3 == 1 {
			add(4, "demo-card", -24.5, "RETURN - SHOE STORE", sp("Shoe Store"), "shopping", sp("GENERAL_MERCHANDISE"), sp("GENERAL_MERCHANDISE_CLOTHING_AND_ACCESSORIES"))
		}
		if i%4 == 0 {
			add(22, "demo-card", 180, "FAMILY CLINIC", sp("Family Clinic"), "medical", sp("MEDICAL"), sp("MEDICAL_PRIMARY_CARE"))
		}
		if i%6 == 0 {
			add(24, "demo-card", 640, "AIRLINE TICKETS", sp("Airline"), "travel", sp("TRAVEL"), sp("TRAVEL_FLIGHTS"))
		}
		if i == 7 {
			add(26, "demo-checking", -75, "MOBILE DEPOSIT", nil, "uncategorized", nil, nil)
		}
		if i == 9 {
			id := add(27, "demo-card", 400, "BIG BOX STORE", sp("Big Box"), "shopping", sp("GENERAL_MERCHANDISE"), sp("GENERAL_MERCHANDISE_SUPERSTORES"))
			second := next + "-02"
			splits = append(splits,
				demoSplit{Txn: id, Amount: 250, Key: "groceries", Notes: "food", Ord: 0},
				demoSplit{Txn: id, Amount: 150, Key: "shopping", Notes: "bills it in the next month", Ord: 1, Date: &second})
		}
	}
	return rows, splits
}

type demoActivityRow struct {
	ID       string
	Account  string
	Security *string
	Date     string
	Name     string
	Type     string
	Subtype  string
	Amount   float64
	Quantity float64
	Price    *float64
	Fees     *float64
}

func fp(v float64) *float64 { return &v }

// investmentActivity is seedInvestmentActivity(): three months of brokerage activity, once.
func investmentActivity(ctx context.Context, tx *db.Tx, now time.Time) error {
	if exists(ctx, tx, "SELECT 1 FROM settings WHERE key='seeded_investment_activity'") || !exists(ctx, tx, "SELECT 1 FROM accounts WHERE id='demo-broker'") {
		return nil
	}
	var rows [][]any
	optional := func(v *float64) any {
		if v == nil {
			return nil
		}
		return money.Amount(money.Float(*v))
	}
	for _, r := range demoActivity(now) {
		rows = append(rows, []any{r.ID, r.Account, r.ID, r.Security, r.Date, r.Name, r.Type, r.Subtype,
			money.Amount(money.Float(r.Amount)), money.Quantity(money.Float(r.Quantity)), optional(r.Price), optional(r.Fees), "simulated"})
	}
	if err := db.Insert(ctx, tx, "investment_transactions(id,account_id,provider_id,security_id,date,name,type,subtype,amount,quantity,price,fees,provenance)", rows); err != nil {
		return err
	}
	_, err := tx.Exec(ctx, `INSERT INTO settings VALUES('seeded_investment_activity','true')`)
	return err
}

// demoActivity is about three months of made-up brokerage activity: monthly deposits and buys, quarterly dividends, a
// sale, a fee and one share transfer between the two accounts (amount 0). Plaid's sign: positive = cash out.
func demoActivity(now time.Time) []demoActivityRow {
	d := func(back int) string { return day(now.Add(-time.Duration(back) * 24 * time.Hour)) }
	var rows []demoActivityRow
	add := func(account string, security *string, date, name, typ, subtype string, amount, quantity float64, price, fees *float64) {
		rows = append(rows, demoActivityRow{fmt.Sprintf("demo-activity:%d", len(rows)+1), account, security, date, name, typ, subtype, amount, quantity, price, fees})
	}
	for _, back := range []int{80, 50, 20} {
		add("demo-broker", nil, d(back), "ACH DEPOSIT", "cash", "deposit", -1500, 0, nil, nil)
		add("demo-broker", sp("vti"), d(back-1), "BUY VTI", "buy", "buy", 1432.1, 5, fp(286.42), fp(0))
		add("demo-ira", sp("bnd"), d(back-2), "BUY BND", "buy", "buy", 365.7, 5, fp(73.14), fp(0))
	}
	add("demo-broker", sp("vti"), d(35), "VTI DIVIDEND", "cash", "dividend", -61.2, 0, nil, nil)
	add("demo-ira", sp("bnd"), d(33), "BND DIVIDEND", "cash", "dividend", -18.45, 0, nil, nil)
	add("demo-broker", sp("msft"), d(27), "SELL MSFT", "sell", "sell", -864.3, -2, fp(432.15), fp(0))
	add("demo-broker", nil, d(15), "ADVISORY FEE", "fee", "account fee", 4.5, 0, nil, fp(4.5))
	add("demo-broker", sp("aapl"), d(9), "JOURNAL TO ROTH IRA", "transfer", "transfer", 0, -3, nil, nil)
	add("demo-ira", sp("aapl"), d(9), "JOURNAL FROM INDIVIDUAL", "transfer", "transfer", 0, 3, nil, nil)
	return rows
}
