// Package money is the only arithmetic on amounts, prices, quantities and benchmark levels: exact decimals, never
// floating point. The database stores each as text with a fixed number of decimals, so every value goes through
// Amount, Quantity or Level on its way in, and SQL never adds, compares or sorts one.
package money

import "github.com/shopspring/decimal"

// Dec is an exact decimal number. Its zero value is 0.
type Dec = decimal.Decimal

// Parse reads a stored or typed number such as "-12.34".
func Parse(s string) (Dec, error) { return decimal.NewFromString(s) }

// Float is the decimal a float prints as: 0.1 is exactly 0.1. For the numbers of made-up data and provider JSON.
func Float(v float64) Dec { return decimal.NewFromFloat(v) }

// Amount is d as the database stores money and prices: 8 decimals, halves rounded away from zero.
func Amount(d Dec) string { return d.StringFixed(8) }

// Quantity is d as the database stores a number of shares: 12 decimals.
func Quantity(d Dec) string { return d.StringFixed(12) }

// Level is d as the database stores a benchmark level: 10 decimals.
func Level(d Dec) string { return d.StringFixed(10) }
