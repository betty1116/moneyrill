# Mac app: matching the web, page by page

The Mac app's screens are native SwiftUI, shared with the iPhone app (`src/app/iOS/App`). The goal is that every page looks
and works like the web version at the same window size. Where the web has nothing to match, the iPhone app is the
reference.

Each page has two screenshots at 1500×950, taken from the same demo data:

- `shots/NN-name-web.png`: a throwaway web copy.
- `shots/NN-name-mac.png`: a throwaway copy of the Debug Mac app.

The screenshots are git-ignored, so the public repository stays small. Make them again with `parity.sh` (see the end
of this file).

Status:

- **close**: same layout, small differences left.
- **layout differs**: the same content, arranged differently from the web.
- **to do**: not started.

## Pages

| #   | Page                               | Status         | Screenshots                                                                                 |
| --- | ---------------------------------- | -------------- | ------------------------------------------------------------------------------------------- |
| 01  | Home                               | close          | [web](shots/01-home-web.png) · [mac](shots/01-home-mac.png)                                 |
| 02  | Accounts                           | close          | [web](shots/02-accounts-web.png) · [mac](shots/02-accounts-mac.png)                         |
| 03  | Account page: checking             | close          | [web](shots/03-account-checking-web.png) · [mac](shots/03-account-checking-mac.png)         |
| 04  | Account page: brokerage            | close          | [web](shots/04-account-brokerage-web.png) · [mac](shots/04-account-brokerage-mac.png)       |
| 05  | Investments                        | close          | [web](shots/05-investments-web.png) · [mac](shots/05-investments-mac.png)                   |
| 06  | Holding details (VTI)              | close          | [web](shots/06-holding-vti-web.png) · [mac](shots/06-holding-vti-mac.png)                   |
| 07  | Transactions                       | close          | [web](shots/07-transactions-web.png) · [mac](shots/07-transactions-mac.png)                 |
| 08  | Transaction details (docked panel) | close          | [web](shots/08-transaction-detail-web.png) · [mac](shots/08-transaction-detail-mac.png)     |
| 09  | Reports: Cash flow                 | close          | [web](shots/09-reports-cash-flow-web.png) · [mac](shots/09-reports-cash-flow-mac.png)       |
| 10  | Reports: Spending                  | close          | [web](shots/10-reports-spending-web.png) · [mac](shots/10-reports-spending-mac.png)         |
| 11  | Reports: Income                    | close          | [web](shots/11-reports-income-web.png) · [mac](shots/11-reports-income-mac.png)             |
| 12  | Category history (Groceries)       | close          | [web](shots/12-category-history-web.png) · [mac](shots/12-category-history-mac.png)         |
| 13  | Settings: Connections              | close          | [web](shots/13-settings-connections-web.png) · [mac](shots/13-settings-connections-mac.png) |
| 14  | Settings: Data                     | close          | [web](shots/14-settings-data-web.png) · [mac](shots/14-settings-data-mac.png)               |
| 15  | Settings: Categories               | close          | [web](shots/15-settings-categories-web.png) · [mac](shots/15-settings-categories-mac.png)   |
| 16  | Settings: Rules                    | close          | [web](shots/16-settings-rules-web.png) · [mac](shots/16-settings-rules-mac.png)             |
| 17  | Settings: Sync                     | close          | [web](shots/17-settings-sync-web.png) · [mac](shots/17-settings-sync-mac.png)               |
| 18  | Settings: Display                  | close          | [web](shots/18-settings-display-web.png) · [mac](shots/18-settings-display-mac.png)         |
| 19  | Settings: Sign-in                  | close          | [web](shots/19-settings-sign-in-web.png) · [mac](shots/19-settings-sign-in-mac.png)         |
| 20  | Merchant history (Whole Market)    | close          | [web](shots/20-merchant-history-web.png) · [mac](shots/20-merchant-history-mac.png)         |
| 21  | Signed out                         | close          | [web](shots/21-signed-out-web.png) · [mac](shots/21-signed-out-mac.png)                     |
| 22  | Add transaction                    | close          | [web](shots/22-add-transaction-web.png) · [mac](shots/22-add-transaction-mac.png)           |
| 23  | Add a manual account               | close          | [web](shots/23-manual-account-web.png) · [mac](shots/23-manual-account-mac.png)             |
| 24  | Create rule                        | layout differs | [web](shots/24-new-rule-web.png) · [mac](shots/24-new-rule-mac.png)                         |

Search is not a page of its own: on the web and the Mac alike, the top bar's search button opens Transactions (07).

Not captured:

- Edit holdings: only a manual brokerage account has it, and the demo data has none, on the web or the Mac.
- The first-run screen: the Mac app's own, so there is nothing on the web to compare it with. `render-setup.sh` draws it: a folder
  is one installation, so running it again is a relaunch.

The Mac's own settings pages (General, iPhone, Backups, Move in, under "This Mac") have nothing on the web to compare with
either. `parity.sh` draws them for the Mac only, as 25 to 30. The list of settings pages therefore differs from the web on
purpose: two headings, and slightly closer rows so all eleven pages fit.

## What differs, page by page

### 01 Home (close)

Fixed: the card links are plain green text, the ranges are the web's small pills, the chart is scaled to the range's
low and high (it was flat), and a link opens its page (not yet tried by clicking). What is left:

- The web also has 1W and Custom ranges (the shared range code has neither yet).
- The Investments card: the web puts BND on a second row; the Mac fits four columns on one row.

### 02 Accounts (close)

Fixed: account rows show the last digits, a sparkline, the "As of" date and a chevron; the chart card has 1M to All
(with 2M and 6M) at the top right, a "Net worth" legend and the dates it covers; the sort button reads "Balance ↓".
What is left: the web's "Export account balances" link and its "simulated history" note (demo data only).

### 03–04 Account page (close)

Now the web's layout: a breadcrumb back to Accounts, the balance and its chart in one card with the ranges (1M to
All, with 2M and 6M) at the top right, then the transactions (or holdings) as the web's table beside the Summary and
Connection status cards. What is left:

- The chart's value labels are on the right; the web puts them on the left.
- Holdings: the web's columns are spread across the card; the Mac's sit to the right.

### 05 Investments (close)

Now the web's: the portfolio card with "All investment accounts" beside its title and the ranges at the top right, the
value with its return, gain and contributions beside it, and the chart; the allocation card (Asset class / Account /
Security, a sentence, one stacked bar, the list) beside the holdings table (Security, Shares, Price, Value, Change,
sorted by the column clicked, Export CSV).

### 06 Holding details (close)

Now the web's drawer: it opens over the right of the window with the page (top bar too) dimmed, and closes with ✕,
Escape or a click on the page. The symbol, the name, the price and its change, the ranges (with 2M and 6M), the chart,
the summary and the accounts. (`SidePanel.swift`, opened by `NativeRoot`.)

### 07 Transactions (close)

Fixed: the filter rail lists When and Accounts as rows (accounts under their bank, with their digits), with the web's
small headings; day headings write the whole date; rows name the account with its digits. What is left: the category
chips are a little larger than the web's.

### 08 Transaction details (close)

Now the web's heading: "TRANSACTION", the name and the amount left-aligned, a "View 101 transactions" link, the
account, institution and status on one line, and the original statement with a copy button. What is left: the fields
(category, date, notes) are a grouped form, where the web has boxed inputs with their labels above.

### 09 Reports: Cash flow (close)

Now the web's: pills for Cash flow, Spending, Income, the range and Filters; income and expenses side by side for each
period with every period named, the legend, the interval and a CSV button. What is left:

- The web has one period row above the two breakdown cards ("Dec 1 – Dec 20, 2026", a period menu); the Mac has a
  period menu in each card.
- The breakdown cards: the web has a small heading ("Spending by category"), "Where it went this month" and an
  "Open Spending →" link at the top; the Mac has the title and the menu, and the link at the bottom.

### 10–11 Reports: Spending and Income (close)

Now the web's: one card with the range as its title and CSV, the donut, and the legend in four columns; the
transactions as the web's table beside the summary.

### 12 Category history (close)

Now the web's layout: the Reports heading, a breadcrumb back to the report ("Spending › Groceries") with the range
and filters, the bars in a card with Monthly / Quarterly / Yearly, the period and CSV, then the period's
transactions (the web's table) beside its summary. What is left: the CSV button is an icon menu, not "CSV".

### 13–19 Settings (close)

Each page is now a column of the web's cards (icon, serif title, sentence, then the controls). The iPhone keeps its
grouped forms. What is left:

- Connections: the web has "Load sandbox samples" on staging. The Mac app has no such button: its sandbox starts
  empty and connects through Plaid Link.
- Rules: the web reorders by dragging; on the Mac, right-click a rule and choose Move up or Move down.
- Sync: the web puts the switch before "Sync automatically"; the Mac puts it after.
- The card at the bottom left: the web shows the environment and "Your workspace". The Mac shows the server address
  (for the iPhone app), the version and Sign out.

### 20 Merchant history (close)

The category history's layout, with Spending / Income in the chart card as on the web, and the Filters pill. Every
month is named under the bars, as on the web (12 too).

### 21 Signed out (close)

Now the web's card: the mark, the name, a line, the passphrase labelled above its field and the button, the version at
the bottom. What is left: the Mac adds "Use a different server" under the card, and the window keeps its title bar.

### 22–23 Add transaction, add a manual account (close)

Both were broken on the Mac: a Mac sheet's form puts labels in a column beside the fields, which cut them off. Now the
web's dialog (`Dialog.swift`): a serif title and ✕, each field labelled above it on a soft fill, Cancel and the action
at the bottom right. What is left: the web starts Add transaction on "Money in"; the Mac starts on "Money out", as the
iPhone does.

### 24 Create rule (close)

Now the web's layout: Settings / Preview changes as tabs, the criteria on the left, the category to apply on the right,
and "Update existing transactions" with the match count at the bottom. What is left: the web's title and ✕ are in the
dialog; the Mac's are in the sheet's bar with Cancel and Save.

## Done so far

- Top bar: the web's pill tabs, the same height on every tab Settings included, and the window buttons kept.
- Home, Accounts and Transactions: the web's grid, widths (largest 1700) and side padding.
- Transactions: the detail panel docks on the right like the web's drawer.
- Reports: the wide layout for Cash flow, Spending and Income (cards in a grid). Not yet the web's exact arrangement:
  see 09–11.
- Settings: every page is the web's cards (`src/app/Shared/Screens/Settings/SettingsCard.swift`), on the Mac only.
- Account page: a heading and the page margins. Not yet the web layout.
- Holding details: the empty sheet now has a size.
- Home card links now open their page.
- Only one copy of the app runs at a time.

## Suggested order

1. ~~Settings (13–19): one shared card style replaces the grouped form.~~ Done.
2. ~~The account page (03–04) and category history (12): the same 2/3 + 1/3 layout, with a breadcrumb.~~ Done.
3. Table rows for transactions and holdings on wide pages: ~~03, 04, 10–12~~ done (`TransactionTable.swift`); ~~05~~ done.
4. ~~Reports (09–11): the side-by-side bars, the one-card donut, the header buttons.~~ Done.
5. ~~Holding details as a docked panel (06), as Transactions does.~~ Done.
6. ~~The small items under "close" (01, 02, 07, 08), such as ranges, digits and sparklines.~~ Done; what remains is
   listed under each page.
7. The pages not yet captured: ~~search, merchant history, signing in~~ done; the sheets and first run are left.

## Making the screenshots again

Everything runs on throwaway data, never on staging or production.

1. Start a throwaway web copy with the demo data: `compose.yaml` in a temporary folder, its own `INSTANCE_NAME` and a
   free `STAGING_PORT`.
2. Create a throwaway passphrase with `POST /api/auth/setup` and keep the `sw_session` cookie in a file.
3. Build the Debug Mac app (the command is in `render-mac.sh`).
4. Run `WEB_URL=http://localhost:<port> WEB_COOKIE=<cookie file> src/app/macOS/parity/parity.sh` for every page, or add a page
   name such as `04-account-brokerage` for one.
5. Afterwards, remove the web copy with `docker compose -p <project> down -v` and delete the folder.

These scripts do the work:

- `websnap.swift` draws a web page with WebKit off screen. It can run a click first, to open a drawer.
- `render-mac.sh` draws a page of the Mac app from its views, so it works while the Mac is locked. An open sheet is
  drawn too. Debug-only variables choose the page: `MONEYRILL_SECTION`, `MONEYRILL_OPEN_ACCOUNT` (a kind or an
  account id), `MONEYRILL_OPEN_HOLDING`, `MONEYRILL_HISTORY`, `MONEYRILL_REPORT_PAGE`, `MONEYRILL_SETTINGS_PAGE` and
  `MONEYRILL_OPEN_FIRST_TRANSACTION`.
