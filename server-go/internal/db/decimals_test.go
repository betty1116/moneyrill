package db

import (
	"go/ast"
	"go/parser"
	"go/token"
	"io/fs"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"
)

const decimals = `(?:\w+\.)?(?:amount|current_balance|holdings_adjustment|quantity|price|value|cost_basis|level|assets|liabilities|net_worth|close|fees)\b`

// SQLite would do each of these in floating point, or compare character by character, without an error.
var decimalMistakes = regexp.MustCompile(`(?i)\b(?:sum|avg|total|min|max|abs|round)\s*\(\s*(?:distinct\s+)?-?\s*` + decimals +
	`|` + decimals + `\s*(?:[-+*/<>]|between\b)` +
	`|[-+*/<>]=?\s*` + decimals +
	`|\border\s+by\s+(?:[\w.]+(?:\s+(?:asc|desc))?\s*,\s*)*` + decimals +
	`|\bas\s+(?:real|numeric|float|double)`)

var isSQL = regexp.MustCompile(`(?i)\b(?:select|insert into|update|delete from|where|order by)\b`)

func TestSQLNeverCalculatesWithDecimals(t *testing.T) {
	for sql, wrong := range map[string]bool{
		"SELECT sum(t.amount) FROM t": true, "SELECT max(price) FROM t": true, "SELECT quantity*price FROM t": true, "SELECT 1 FROM t WHERE amount < 0": true,
		"SELECT 1 FROM t WHERE 0 < t.amount": true, "SELECT 1 FROM t ORDER BY date DESC, amount": true, "SELECT CAST(x AS real) FROM t": true, "SELECT -amount FROM t": true,
		"SELECT max(date), amount FROM t ORDER BY date, id": false, "UPDATE t SET amount=$1, price=excluded.price": false, "SELECT CAST(b.current_balance AS text) AS balance FROM b": false,
	} {
		if decimalMistakes.MatchString(sql) != wrong {
			t.Errorf("%s: want a mistake %v", sql, wrong)
		}
	}
	checked := 0
	err := filepath.WalkDir("../..", func(path string, e fs.DirEntry, err error) error {
		if err != nil || e.IsDir() || !strings.HasSuffix(path, ".go") || strings.HasSuffix(path, "_test.go") {
			return err
		}
		file, err := parser.ParseFile(token.NewFileSet(), path, nil, 0)
		if err != nil {
			return err
		}
		ast.Inspect(file, func(n ast.Node) bool {
			if lit, ok := n.(*ast.BasicLit); ok && lit.Kind == token.STRING {
				if s, _ := strconv.Unquote(lit.Value); isSQL.MatchString(s) {
					checked++
					if m := decimalMistakes.FindString(s); m != "" {
						t.Errorf("%s: %q in SQL: read the rows and calculate with internal/money", path, m)
					}
				}
			}
			return true
		})
		return nil
	})
	if err != nil || checked < 40 {
		t.Fatalf("%d statements checked, %v", checked, err)
	}
}
