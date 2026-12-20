// Package monarch is the one-off Monarch CSV import's pure logic: parsing, account matching and the overlap plan
// (server/lib/monarch.ts). Bank and card accounts only. Nothing here touches the database or logs row contents.
package monarch

import (
	"errors"
	"fmt"
	"math/big"
	"regexp"
	"sort"
	"strings"
	"time"

	"github.com/betty1116/moneyrill/server-go/internal/jstext"
)

const MaxRows = 20000

// MatchDays: Plaid and Monarch can disagree on a transaction's date by a few days (posted vs purchase date).
const MatchDays = 3

// ParseCSV is RFC 4180: quoted fields, doubled quotes, commas and line breaks inside quotes, CRLF, a leading BOM.
func ParseCSV(input string) ([][]string, error) {
	text := strings.TrimPrefix(input, "\ufeff")
	var rows [][]string
	var row []string
	var field strings.Builder
	quoted := false
	for i := 0; i < len(text); i++ {
		c := text[i]
		switch {
		case quoted:
			if c == '"' {
				if i+1 < len(text) && text[i+1] == '"' {
					field.WriteByte('"')
					i++
				} else {
					quoted = false
				}
			} else {
				field.WriteByte(c)
			}
		case c == '"':
			quoted = true
		case c == ',':
			row = append(row, field.String())
			field.Reset()
		case c == '\n' || c == '\r':
			if c == '\r' && i+1 < len(text) && text[i+1] == '\n' {
				i++
			}
			row = append(row, field.String())
			rows = append(rows, row)
			row = nil
			field.Reset()
		default:
			field.WriteByte(c)
		}
	}
	if quoted {
		return nil, errors.New("The file has a quote that is never closed")
	}
	if field.Len() > 0 || len(row) > 0 {
		row = append(row, field.String())
		rows = append(rows, row)
	}
	out := rows[:0]
	for _, r := range rows {
		if !(len(r) == 1 && jstext.Trim(r[0]) == "") {
			out = append(out, r)
		}
	}
	return out, nil
}

type Row struct {
	Line                                                int
	Date, Merchant, Category, Account, Statement, Notes string
	Amount                                              string // provider sign: positive = money out (Monarch's own sign is the opposite)
	ID                                                  string
}

var required = []string{"Date", "Merchant", "Category", "Account", "Original Statement", "Notes", "Amount", "Id"}
var dateRe = regexp.MustCompile(`^(\d{4})-(\d{2})-(\d{2})$`)
var amountRe = regexp.MustCompile(`^-?\d*\.?\d+$`)

func realDate(v string) bool {
	m := dateRe.FindStringSubmatch(v)
	if m == nil {
		return false
	}
	var y, mo, d int
	fmt.Sscanf(m[1]+" "+m[2]+" "+m[3], "%d %d %d", &y, &mo, &d)
	if y < 100 { // Date.UTC reads years 0-99 as 1900-1999, so the round trip never matches
		return false
	}
	t := time.Date(y, time.Month(mo), d, 0, 0, 0, 0, time.UTC)
	return t.Format("2006-01-02") == v
}

// negate is new Decimal(s).neg().toFixed() for a plain decimal string: no trailing zeros, no "-0".
func negate(s string) string {
	neg := strings.HasPrefix(s, "-")
	s = strings.TrimPrefix(s, "-")
	whole, frac, _ := strings.Cut(s, ".")
	whole = strings.TrimLeft(whole, "0")
	frac = strings.TrimRight(frac, "0")
	if whole == "" {
		whole = "0"
	}
	out := whole
	if frac != "" {
		out += "." + frac
	}
	if out == "0" || neg { // the sign flips: money out was written without one, money in with "-"
		return out
	}
	return "-" + out
}

// ParseMonarchCSV: rows that could not be read are counted by line number only; their contents are never reported.
func ParseMonarchCSV(text string) ([]Row, []int, error) {
	table, err := ParseCSV(text)
	if err != nil {
		return nil, nil, err
	}
	if len(table) == 0 {
		return nil, nil, errors.New("The file is empty")
	}
	header := make([]string, len(table[0]))
	for i, h := range table[0] {
		header[i] = jstext.Trim(h)
	}
	at := map[string]int{}
	for _, name := range required {
		at[name] = -1
		for i, h := range header {
			if h == name {
				at[name] = i
				break
			}
		}
		if at[name] < 0 {
			return nil, nil, fmt.Errorf(`This does not look like a Monarch export: no "%s" column`, name)
		}
	}
	if len(table)-1 > MaxRows {
		return nil, nil, fmt.Errorf("The file has more than %d rows", MaxRows)
	}
	rows := []Row{}
	invalid := []int{}
	for i, cells := range table[1:] {
		line := i + 2
		if len(cells) != len(header) {
			invalid = append(invalid, line)
			continue
		}
		get := func(name string) string { return jstext.Trim(cells[at[name]]) }
		date, id, account := get("Date"), get("Id"), get("Account")
		raw := strings.Map(func(r rune) rune {
			if r == '$' || r == ',' || strings.ContainsRune("\t\n\v\f\r \u00a0\u1680\u2028\u2029\u202f\u205f\u3000\ufeff", r) || (r >= 0x2000 && r <= 0x200a) {
				return -1
			}
			return r
		}, get("Amount"))
		if !realDate(date) || id == "" || jstext.Len(id) > 100 || account == "" || !amountRe.MatchString(raw) {
			invalid = append(invalid, line)
			continue
		}
		rows = append(rows, Row{
			Line: line, Date: date, Merchant: get("Merchant"), Category: get("Category"), Account: account,
			Statement: get("Original Statement"), Notes: jstext.Prefix(jstext.Trim(cells[at["Notes"]]), 2000),
			Amount: negate(raw), ID: id,
		})
	}
	return rows, invalid, nil
}

var maskParens = regexp.MustCompile(`\(([^()]*)\)\s*$`)
var lastFour = regexp.MustCompile(`(\d{4})$`)

// MaskOf is the last four digits Monarch prints in an account's name: "Rewards Card (...1111)" -> "1111". Empty when
// there are none.
func MaskOf(label string) string {
	m := maskParens.FindStringSubmatch(jstext.Trim(label))
	if m == nil {
		return ""
	}
	if d := lastFour.FindStringSubmatch(jstext.Trim(strings.TrimLeft(m[1], "."))); d != nil {
		return d[1]
	}
	return ""
}

type LocalAccount struct{ ID, Name, Institution, Mask string }

type PlaidRow struct {
	ID, AccountID, Date, Amount string
	CategoryID                  *int64
	Notes                       string
}

type Input struct {
	Rows        []Row
	Accounts    []LocalAccount
	Plaid       []PlaidRow
	ImportedIDs map[string]bool
	Categories  map[string]int64 // lower-case name -> id
	Uncategoriz *int64           // the fallback category, never written as a choice
	Today       string
}

type AccountSummary struct {
	Label                                                  string
	Rows                                                   int
	Matched, Skipped                                       *string
	ToImport, ToMerge, KeptYours, LeftOut, AlreadyImported int
}

type NewTransaction struct {
	AccountID, ExternalID, Date, Amount, Name string
	MerchantName                              *string
	Notes                                     string
	CategoryID                                *int64
	NewCategory                               *string
}

type Merge struct {
	ID          string
	CategoryID  *int64
	NewCategory *string
	Notes       string
}

type NewCategory struct {
	Name   string
	Rows   int
	Income bool
}

type Totals struct{ Rows, NotBankOrCard, ToImport, ToMerge, KeptYours, LeftOut, AlreadyImported int }

type Plan struct {
	Accounts      []AccountSummary
	Insert        []NewTransaction
	Merge         []Merge
	NewCategories []NewCategory
	FutureRows    int
	Totals        Totals
}

func dayNumber(iso string) int64 {
	t, _ := time.Parse("2006-01-02", iso)
	return t.Unix() / 86400
}
func daysApart(a, b string) int64 {
	d := dayNumber(a) - dayNumber(b)
	if d < 0 {
		return -d
	}
	return d
}
func addDays(iso string, n int) string {
	t, _ := time.Parse("2006-01-02", iso)
	return t.AddDate(0, 0, n).Format("2006-01-02")
}

func dec(s string) *big.Rat {
	r, ok := new(big.Rat).SetString(s)
	if !ok {
		return new(big.Rat)
	}
	return r
}

func sp(s string) *string { return &s }

// Plan: Plaid keeps everything it has; Monarch fills in. Per account: a Monarch row dated before the window (Plaid's
// first day minus a few) is added; one inside it is matched to a Plaid row (same amount, a few days apart, one to one)
// and only donates its category and notes where the Plaid row has none of yours; one inside the window with no match is
// left out rather than risk a duplicate.
func MakePlan(in Input) Plan {
	byMask := map[string][]LocalAccount{}
	for _, a := range in.Accounts {
		byMask[a.Mask] = append(byMask[a.Mask], a)
	}
	var order []string // groups in the order their first row appeared, like a JS Map
	groups := map[string][]Row{}
	for _, r := range in.Rows {
		if _, ok := groups[r.Account]; !ok {
			order = append(order, r.Account)
		}
		groups[r.Account] = append(groups[r.Account], r)
	}
	var plan Plan
	var created []NewCategory
	createdAt := map[string]int{}
	resolve := func(name string) (*int64, *string) {
		clean := jstext.Prefix(jstext.Trim(name), 60)
		if clean == "" || strings.ToLower(clean) == "uncategorized" {
			return nil, nil
		}
		if id, ok := in.Categories[strings.ToLower(clean)]; ok {
			if in.Uncategoriz != nil && id == *in.Uncategoriz {
				return nil, nil
			}
			return &id, nil
		}
		return nil, &clean
	}
	note := func(name, amount string) {
		key := strings.ToLower(name)
		i, ok := createdAt[key]
		if !ok {
			i = len(created)
			createdAt[key] = i
			created = append(created, NewCategory{Name: name, Income: true})
		}
		created[i].Rows++
		if dec(amount).Sign() >= 0 {
			created[i].Income = false
		}
	}
	for _, label := range order {
		all := groups[label]
		mask := MaskOf(label)
		var candidates []LocalAccount
		if mask != "" {
			candidates = byMask[mask]
		}
		sum := AccountSummary{Label: label, Rows: len(all)}
		switch {
		case mask == "":
			sum.Skipped = sp("No account number in its name (not a bank or card account here)")
		case len(candidates) == 0:
			sum.Skipped = sp("No bank or card account ending " + mask + " here")
		case len(candidates) > 1:
			sum.Skipped = sp("More than one account ends " + mask + ", so it cannot be matched safely")
		}
		if sum.Skipped != nil {
			plan.Accounts = append(plan.Accounts, sum)
			continue
		}
		account := candidates[0]
		sum.Matched = sp(account.Name + " (…" + account.Mask + ") · " + account.Institution)
		var ours []PlaidRow
		first := ""
		for _, p := range in.Plaid {
			if p.AccountID == account.ID {
				ours = append(ours, p)
				if first == "" || p.Date < first {
					first = p.Date
				}
			}
		}
		windowStart := ""
		if first != "" {
			windowStart = addDays(first, -MatchDays)
		}
		free := map[string]bool{}
		for _, p := range ours {
			free[p.ID] = true
		}
		sorted := append([]Row{}, all...)
		sort.SliceStable(sorted, func(i, j int) bool {
			if sorted[i].Date != sorted[j].Date {
				return sorted[i].Date < sorted[j].Date
			}
			return sorted[i].Line < sorted[j].Line
		})
		for _, row := range sorted {
			if row.Date > in.Today {
				plan.FutureRows++
				continue
			}
			if in.ImportedIDs[row.ID] {
				sum.AlreadyImported++
				continue
			}
			categoryID, fresh := resolve(row.Category)
			if first == "" || row.Date < windowStart {
				name := row.Statement
				if name == "" {
					name = row.Merchant
				}
				if name == "" {
					name = "Imported transaction"
				}
				var merchant *string
				if row.Merchant != "" {
					merchant = sp(row.Merchant)
				}
				plan.Insert = append(plan.Insert, NewTransaction{account.ID, row.ID, row.Date, row.Amount, name, merchant, row.Notes, categoryID, fresh})
				if fresh != nil {
					note(*fresh, row.Amount)
				}
				sum.ToImport++
				continue
			}
			var best *PlaidRow
			for i := range ours {
				p := &ours[i]
				if !free[p.ID] || dec(p.Amount).Cmp(dec(row.Amount)) != 0 {
					continue
				}
				gap := daysApart(p.Date, row.Date)
				if gap <= MatchDays && (best == nil || gap < daysApart(best.Date, row.Date)) {
					best = p
				}
			}
			if best == nil {
				sum.LeftOut++
				continue
			}
			delete(free, best.ID)
			wantsCategory := best.CategoryID == nil && (categoryID != nil || fresh != nil)
			wantsNotes := best.Notes == "" && row.Notes != ""
			if wantsCategory || wantsNotes {
				m := Merge{ID: best.ID}
				if wantsCategory {
					m.CategoryID, m.NewCategory = categoryID, fresh
				}
				if wantsNotes {
					m.Notes = row.Notes
				}
				plan.Merge = append(plan.Merge, m)
				if wantsCategory && fresh != nil {
					note(*fresh, row.Amount)
				}
				sum.ToMerge++
			} else {
				sum.KeptYours++
			}
		}
		plan.Accounts = append(plan.Accounts, sum)
	}
	sort.SliceStable(plan.Accounts, func(i, j int) bool { return plan.Accounts[i].Rows > plan.Accounts[j].Rows })
	sort.SliceStable(created, func(i, j int) bool { return created[i].Rows > created[j].Rows })
	plan.NewCategories = created
	plan.Totals.Rows = len(in.Rows)
	for _, s := range plan.Accounts {
		if s.Skipped != nil {
			plan.Totals.NotBankOrCard += s.Rows
		}
		plan.Totals.ToImport += s.ToImport
		plan.Totals.ToMerge += s.ToMerge
		plan.Totals.KeptYours += s.KeptYours
		plan.Totals.LeftOut += s.LeftOut
		plan.Totals.AlreadyImported += s.AlreadyImported
	}
	return plan
}
