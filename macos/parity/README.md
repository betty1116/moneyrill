# Mac app: matching the web, page by page

The Mac app's screens are native SwiftUI, shared with the iPhone app (`ios/App`). The goal is that every page looks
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
| 05  | Investments                        | layout differs | [web](shots/05-investments-web.png) · [mac](shots/05-investments-mac.png)                   |
| 06  | Holding details (VTI)              | layout differs | [web](shots/06-holding-vti-web.png) · [mac](shots/06-holding-vti-mac.png)                   |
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

Not captured yet, all to do:

- Search
- The sign-in screen and the first-run screen
- Merchant history
- Sheets: add a manual account, edit holdings, edit a rule, add a transaction

## What differs, page by page

### 01 Home (close)

- Web range buttons: 1W, 1M, 3M, YTD, 1Y, All and Custom. Mac: 1M, 3M, YTD, 1Y, All in a segmented control.
- Card links:
  - The web's are plain green text ("Cash flow →"); the Mac's are filled pills.
  - On the Mac they did nothing, and Home redrew its chart with another tab's figures. Fixed (the Mac follows the tab
    a link picks), but not yet tried by clicking.
- The net worth chart is flatter on the Mac: the web scales it to the range's low and high.
- The Investments card: the web puts BND on a second row; the Mac fits four columns on one row.

### 02 Accounts (close)

- Account rows: the web shows the last four digits, a sparkline, "As of" date and a chevron. The Mac shows the name,
  the institution and the balance.
- The chart card: the web has 1M, 2M, 3M, 6M, YTD, 1Y, All at the top right, a "Net worth" legend, the "simulated
  history" note and "Export account balances". The Mac has five ranges centred, and none of the rest.
- Sort: the web's button reads "Balance ↓"; the Mac's is an icon.

### 03–04 Account page (close)

Now the web's layout: a breadcrumb back to Accounts, the balance and its chart in one card with the ranges (1M to
All, with 2M and 6M) at the top right, then the transactions (or holdings) as the web's table beside the Summary and
Connection status cards. What is left:

- The chart's value labels are on the right; the web puts them on the left.
- Holdings: the web's columns are spread across the card; the Mac's sit to the right.

### 05 Investments (layout differs)

- Portfolio card:
  - The web puts the account picker ("All investment accounts") beside the title and the ranges (1M…All, with 6M) at
    the top right.
  - The Mac has a filter icon at the top right of the page, and the ranges centred under the chart.
- Allocation: the web has an Asset class / Account / Security switch, a sentence ("Mostly US equities, 61%…") and one
  stacked bar. The Mac has the list only.
- Holdings: the web is a table (Shares, Price, Value, Change) with Export CSV. The Mac shows bars per holding.

### 06 Holding details (layout differs)

- The web opens a drawer on the right, over the page, like the transaction panel. The Mac opens a centred sheet with
  Done.
- The sheet was empty on the Mac (a list in a Mac sheet has no size). Fixed: it now has a minimum size and shows the
  chart, the summary and the accounts.
- The web's ranges are 1M, 2M, 3M, 6M, YTD, 1Y, All. The Mac's are 1M, 3M, YTD, 1Y, All.

### 07 Transactions (close)

- The filter sidebar: the web lists When and Accounts as plain rows. The Mac shows chips, as on the iPhone.
- Day headings: the web writes "December 21, 2026". The Mac writes "Mon, Dec 21", "Today" and "Yesterday".
- Rows: the web adds the account digits ("Everyday card (…7204)").

### 08 Transaction details (close)

- The web's panel:
  - A left-aligned name and amount, with a "View 101 transactions" link.
  - The fields (date, category, notes) as boxed inputs.
- The Mac's panel:
  - A centred icon, name and amount.
  - A grouped form, with the history link as a row.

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

## Done so far

- Top bar: the web's pill tabs, the same height on every tab Settings included, and the window buttons kept.
- Home, Accounts and Transactions: the web's grid, widths (largest 1700) and side padding.
- Transactions: the detail panel docks on the right like the web's drawer.
- Reports: the wide layout for Cash flow, Spending and Income (cards in a grid). Not yet the web's exact arrangement:
  see 09–11.
- Settings: every page is the web's cards (`ios/App/Screens/Settings/SettingsCard.swift`), on the Mac only.
- Account page: a heading and the page margins. Not yet the web layout.
- Holding details: the empty sheet now has a size.
- Home card links now open their page.
- Only one copy of the app runs at a time.

## Suggested order

1. ~~Settings (13–19): one shared card style replaces the grouped form.~~ Done.
2. ~~The account page (03–04) and category history (12): the same 2/3 + 1/3 layout, with a breadcrumb.~~ Done.
3. Table rows for transactions and holdings on wide pages: ~~03, 04, 10–12~~ done (`TransactionTable.swift`); 05 left.
4. ~~Reports (09–11): the side-by-side bars, the one-card donut, the header buttons.~~ Done.
5. Holding details as a docked panel (06), as Transactions does.
6. The small items under "close" (01, 02, 07, 08), such as ranges, digits and sparklines.
7. The pages not yet captured.

## Making the screenshots again

Everything runs on throwaway data, never on staging or production.

1. Start a throwaway web copy with the demo data: `compose.yaml` in a temporary folder, its own `INSTANCE_NAME` and a
   free `STAGING_PORT`.
2. Create a throwaway passphrase with `POST /api/auth/setup` and keep the `sw_session` cookie in a file.
3. Build the Debug Mac app (the command is in `render-mac.sh`).
4. Run `WEB_URL=http://localhost:<port> WEB_COOKIE=<cookie file> macos/parity/parity.sh` for every page, or add a page
   name such as `04-account-brokerage` for one.
5. Afterwards, remove the web copy with `docker compose -p <project> down -v` and delete the folder.

These scripts do the work:

- `websnap.swift` draws a web page with WebKit off screen. It can run a click first, to open a drawer.
- `render-mac.sh` draws a page of the Mac app from its views, so it works while the Mac is locked. An open sheet is
  drawn too. Debug-only variables choose the page: `MONEYRILL_SECTION`, `MONEYRILL_OPEN_ACCOUNT` (a kind or an
  account id), `MONEYRILL_OPEN_HOLDING`, `MONEYRILL_HISTORY`, `MONEYRILL_REPORT_PAGE`, `MONEYRILL_SETTINGS_PAGE` and
  `MONEYRILL_OPEN_FIRST_TRANSACTION`.
