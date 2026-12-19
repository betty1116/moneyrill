// Package plaid is the few Plaid API calls Moneyrill makes, over plain HTTPS and JSON (no SDK): the same requests the
// Node server's plaid client sends.
package plaid

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"time"
)

type Client struct {
	Base     string // https://sandbox.plaid.com or https://production.plaid.com
	ClientID string
	Secret   string
	HTTP     *http.Client
}

// New picks the base address for the environment ("sandbox" or "production").
func New(env, clientID, secret string) *Client {
	base := "https://sandbox.plaid.com"
	if env == "production" {
		base = "https://production.plaid.com"
	}
	return &Client{Base: base, ClientID: clientID, Secret: secret, HTTP: &http.Client{Timeout: 25 * time.Second}}
}

// Error is a failed call. Code is Plaid's error_code when it sent one (empty for a network failure).
type Error struct {
	Code    string
	Message string
	Status  int
}

func (e *Error) Error() string {
	if e.Code != "" {
		return e.Code
	}
	return e.Message
}

// CodeOf is the error code of any error, or "" when it is not a Plaid one.
func CodeOf(err error) string {
	if e, ok := err.(*Error); ok {
		return e.Code
	}
	return ""
}

// Call posts req (with the client's credentials added) and decodes the answer into out.
func (c *Client) Call(ctx context.Context, path string, req map[string]any, out any) error {
	body := map[string]any{"client_id": c.ClientID, "secret": c.Secret}
	for k, v := range req {
		body[k] = v
	}
	b, _ := json.Marshal(body)
	hr, err := http.NewRequestWithContext(ctx, "POST", c.Base+path, bytes.NewReader(b))
	if err != nil {
		return &Error{Message: err.Error()}
	}
	hr.Header.Set("Content-Type", "application/json")
	res, err := c.HTTP.Do(hr)
	if err != nil {
		return &Error{Message: err.Error()}
	}
	defer res.Body.Close()
	raw, _ := io.ReadAll(io.LimitReader(res.Body, 64<<20))
	if res.StatusCode >= 400 {
		var e struct {
			ErrorCode string `json:"error_code"`
		}
		_ = json.Unmarshal(raw, &e)
		return &Error{Code: e.ErrorCode, Status: res.StatusCode, Message: fmt.Sprintf("Request failed with status code %d", res.StatusCode)}
	}
	if out == nil {
		return nil
	}
	if err := json.Unmarshal(raw, out); err != nil {
		return &Error{Message: "Unreadable answer from Plaid"}
	}
	return nil
}

type Balances struct {
	Current             *float64 `json:"current"`
	ISOCurrencyCode     *string  `json:"iso_currency_code"`
	LastUpdatedDatetime *string  `json:"last_updated_datetime"`
}

type Account struct {
	AccountID string   `json:"account_id"`
	Type      string   `json:"type"`
	Name      string   `json:"name"`
	Mask      *string  `json:"mask"`
	Balances  Balances `json:"balances"`
}

type Security struct {
	SecurityID       string  `json:"security_id"`
	TickerSymbol     *string `json:"ticker_symbol"`
	Name             *string `json:"name"`
	IsCashEquivalent *bool   `json:"is_cash_equivalent"`
	Type             *string `json:"type"`
}

type Holding struct {
	AccountID        string   `json:"account_id"`
	SecurityID       string   `json:"security_id"`
	Quantity         *float64 `json:"quantity"`
	InstitutionPrice *float64 `json:"institution_price"`
	InstitutionValue *float64 `json:"institution_value"`
	CostBasis        *float64 `json:"cost_basis"`
}

type Item struct {
	ItemID                string   `json:"item_id"`
	InstitutionID         *string  `json:"institution_id"`
	ConsentExpirationTime *string  `json:"consent_expiration_time"`
	BilledProducts        []string `json:"billed_products"`
}

type Category struct {
	Primary  *string `json:"primary"`
	Detailed *string `json:"detailed"`
}

type Transaction struct {
	TransactionID          string    `json:"transaction_id"`
	AccountID              string    `json:"account_id"`
	Amount                 float64   `json:"amount"`
	Date                   string    `json:"date"`
	AuthorizedDate         *string   `json:"authorized_date"`
	Name                   *string   `json:"name"`
	MerchantName           *string   `json:"merchant_name"`
	Pending                bool      `json:"pending"`
	PendingTransactionID   *string   `json:"pending_transaction_id"`
	ISOCurrencyCode        *string   `json:"iso_currency_code"`
	UnofficialCurrencyCode *string   `json:"unofficial_currency_code"`
	PersonalFinanceCat     *Category `json:"personal_finance_category"`
}

type InvestmentTransaction struct {
	ID                     string   `json:"investment_transaction_id"`
	AccountID              string   `json:"account_id"`
	SecurityID             *string  `json:"security_id"`
	Date                   string   `json:"date"`
	Name                   *string  `json:"name"`
	Quantity               *float64 `json:"quantity"`
	Amount                 float64  `json:"amount"`
	Price                  *float64 `json:"price"`
	Fees                   *float64 `json:"fees"`
	Type                   string   `json:"type"`
	Subtype                *string  `json:"subtype"`
	ISOCurrencyCode        *string  `json:"iso_currency_code"`
	UnofficialCurrencyCode *string  `json:"unofficial_currency_code"`
	CancelTransactionID    *string  `json:"cancel_transaction_id"`
}

func (c *Client) ItemGet(ctx context.Context, token string) (Item, error) {
	var r struct{ Item Item }
	err := c.Call(ctx, "/item/get", map[string]any{"access_token": token}, &r)
	return r.Item, err
}

func (c *Client) InstitutionName(ctx context.Context, id string) (string, error) {
	var r struct {
		Institution struct{ Name string } `json:"institution"`
	}
	err := c.Call(ctx, "/institutions/get_by_id", map[string]any{"institution_id": id, "country_codes": []string{"US"}}, &r)
	return r.Institution.Name, err
}

func (c *Client) ExchangePublicToken(ctx context.Context, public string) (itemID, access string, err error) {
	var r struct {
		ItemID      string `json:"item_id"`
		AccessToken string `json:"access_token"`
	}
	err = c.Call(ctx, "/item/public_token/exchange", map[string]any{"public_token": public}, &r)
	return r.ItemID, r.AccessToken, err
}

func (c *Client) Accounts(ctx context.Context, token string) ([]Account, error) {
	var r struct{ Accounts []Account }
	err := c.Call(ctx, "/accounts/get", map[string]any{"access_token": token}, &r)
	return r.Accounts, err
}

type Holdings struct {
	Accounts   []Account  `json:"accounts"`
	Securities []Security `json:"securities"`
	Holdings   []Holding  `json:"holdings"`
}

func (c *Client) InvestmentHoldings(ctx context.Context, token string) (Holdings, error) {
	var r Holdings
	err := c.Call(ctx, "/investments/holdings/get", map[string]any{"access_token": token}, &r)
	return r, err
}

type SyncPage struct {
	Added    []Transaction `json:"added"`
	Modified []Transaction `json:"modified"`
	Removed  []struct {
		TransactionID string `json:"transaction_id"`
	} `json:"removed"`
	NextCursor string `json:"next_cursor"`
	HasMore    bool   `json:"has_more"`
}

func (c *Client) TransactionsSync(ctx context.Context, token, cursor string) (SyncPage, error) {
	req := map[string]any{"access_token": token, "count": 500, "options": map[string]any{"include_personal_finance_category": true}}
	if cursor != "" {
		req["cursor"] = cursor
	}
	var r SyncPage
	err := c.Call(ctx, "/transactions/sync", req, &r)
	return r, err
}

type InvestmentPage struct {
	Transactions []InvestmentTransaction `json:"investment_transactions"`
	Securities   []Security              `json:"securities"`
	Total        int                     `json:"total_investment_transactions"`
}

func (c *Client) InvestmentTransactions(ctx context.Context, token, from, to string, count, offset int) (InvestmentPage, error) {
	var r InvestmentPage
	err := c.Call(ctx, "/investments/transactions/get", map[string]any{"access_token": token, "start_date": from, "end_date": to,
		"options": map[string]any{"count": count, "offset": offset}}, &r)
	return r, err
}

func (c *Client) LinkTokenCreate(ctx context.Context, params map[string]any) (string, error) {
	var r struct {
		LinkToken string `json:"link_token"`
	}
	err := c.Call(ctx, "/link/token/create", params, &r)
	return r.LinkToken, err
}

func (c *Client) ItemRemove(ctx context.Context, token string) error {
	return c.Call(ctx, "/item/remove", map[string]any{"access_token": token}, nil)
}

func (c *Client) SandboxPublicToken(ctx context.Context, institution string, products []string) (string, error) {
	var r struct {
		PublicToken string `json:"public_token"`
	}
	err := c.Call(ctx, "/sandbox/public_token/create", map[string]any{"institution_id": institution, "initial_products": products}, &r)
	return r.PublicToken, err
}
