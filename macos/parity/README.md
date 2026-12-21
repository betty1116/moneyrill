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
| 03  | Account page: checking             | layout differs | [web](shots/03-account-checking-web.png) · [mac](shots/03-account-checking-mac.png)         |
| 04  | Account page: brokerage            | layout differs | [web](shots/04-account-brokerage-web.png) · [mac](shots/04-account-brokerage-mac.png)       |
| 05  | Investments                        | layout differs | [web](shots/05-investments-web.png) · [mac](shots/05-investments-mac.png)                   |
| 06  | Holding details (VTI)              | layout differs | [web](shots/06-holding-vti-web.png) · [mac](shots/06-holding-vti-mac.png)                   |
| 07  | Transactions                       | close          | [web](shots/07-transactions-web.png) · [mac](shots/07-transactions-mac.png)                 |
| 08  | Transaction details (docked panel) | close          | [web](shots/08-transaction-detail-web.png) · [mac](shots/08-transaction-detail-mac.png)     |
| 09  | Reports: Cash flow                 | layout differs | [web](shots/09-reports-cash-flow-web.png) · [mac](shots/09-reports-cash-flow-mac.png)       |
| 10  | Reports: Spending                  | layout differs | [web](shots/10-reports-spending-web.png) · [mac](shots/10-reports-spending-mac.png)         |
| 11  | Reports: Income                    | layout differs | [web](shots/11-reports-income-web.png) · [mac](shots/11-reports-income-mac.png)             |
| 12  | Category history (Groceries)       | layout differs | [web](shots/12-category-history-web.png) · [mac](shots/12-category-history-mac.png)         |
| 13  | Settings: Connections              | layout differs | [web](shots/13-settings-connections-web.png) · [mac](shots/13-settings-connections-mac.png) |
| 14  | Settings: Data                     | layout differs | [web](shots/14-settings-data-web.png) · [mac](shots/14-settings-data-mac.png)               |
| 15  | Settings: Categories               | layout differs | [web](shots/15-settings-categories-web.png) · [mac](shots/15-settings-categories-mac.png)   |
| 16  | Settings: Rules                    | layout differs | [web](shots/16-settings-rules-web.png) · [mac](shots/16-settings-rules-mac.png)             |
| 17  | Settings: Sync                     | layout differs | [web](shots/17-settings-sync-web.png) · [mac](shots/17-settings-sync-mac.png)               |
| 18  | Settings: Display                  | layout differs | [web](shots/18-settings-display-web.png) · [mac](shots/18-settings-display-mac.png)         |
| 19  | Settings: Sign-in                  | layout differs | [web](shots/19-settings-sign-in-web.png) · [mac](shots/19-settings-sign-in-mac.png)         |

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

### 03–04 Account page (layout differs)

- Web layout:
  - A breadcrumb ("Accounts / Everyday checking …1038") in place of a big title.
  - A chart card with the balance, the change and "As of" on the left, and the ranges (including 2M and 6M) on the
    right.
  - Below it, two columns: Transactions (or Holdings) at 2/3 width, and the Summary and Connection status cards at
    1/3.
- The Mac has the iPhone's single list: the balance, then transactions or holdings, then the summary, all one column.
- Transactions: the web uses table rows (name, category, account, amount). The Mac uses the iPhone's rows with icons.
- Holdings: the web is a table with Security, Price, Shares and Value columns. The Mac stacks three lines per holding.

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

### 09 Reports: Cash flow (layout differs)

- Chart: the web draws income and expenses as bars side by side, with every month labelled. The Mac draws income up
  and expenses down from zero, labelling every third month.
- Header: the web has Cash flow, Spending, Income, "This year" and Filters as separate pill buttons. The Mac uses a
  segmented control, a "This year" menu and a filter icon.
- The web has a CSV button and a date-range row above the two cards; the Mac has neither.

### 10–11 Reports: Spending and Income (layout differs)

- Web: one card, with the donut on the left and the legend in four columns. Mac: two cards, the donut, then the legend
  as a list.
- Transactions: web table rows, Mac iPhone rows (as 03).
- Header as 09.

### 12 Category history (layout differs)

- The web keeps the Reports title, with a breadcrumb ("Spending › Groceries") and "This year" and Filters.
- The web's chart card has Monthly, Quarterly and Yearly, a period menu and CSV. Under it, a heading ("December 2026
  (so far)"), then Transactions at 2/3 and Summary at 1/3.
- The Mac has the iPhone layout: a big category title, then the chart, the period picker and a full-width list.

### 13–19 Settings (layout differs)

- Web:
  - Each section is its own card: an icon, a serif title, a sentence, then a row of buttons.
  - Data has two cards; Sync has two cards (Schedule and Activity).
- Mac:
  - One big card holding the iPhone's grouped form, centred and narrower than the card.
- Connections: the web shows "Sandbox connections", "Load sandbox samples", "Add an account" and "Sync connected
  accounts". The Mac shows "No connections yet." and "Add an account".
- The card at the bottom left: the web shows the environment and "Your workspace". The Mac shows the server address,
  the version and Sign out.
- The web has a footer line (stored locally, environment, version); the Mac has none.

## Done so far

- Top bar: the web's pill tabs, the same height on every tab Settings included, and the window buttons kept.
- Home, Accounts and Transactions: the web's grid, widths (largest 1700) and side padding.
- Transactions: the detail panel docks on the right like the web's drawer.
- Reports: the wide layout for Cash flow, Spending and Income (cards in a grid). Not yet the web's exact arrangement:
  see 09–11.
- Settings:
  - Rules: search and Create rule are in the page, not the window's title bar.
  - Sign-in: the passphrase fields have a border.
  - Sync: no longer mentions Docker on the Mac.
- Account page: a heading and the page margins. Not yet the web layout.
- Holding details: the empty sheet now has a size.
- Home card links now open their page.
- Only one copy of the app runs at a time.

## Suggested order

1. Settings (13–19): one shared card style (icon, title, sentence, buttons) replaces the grouped form. That fixes seven
   pages.
2. The account page (03–04) and category history (12): the same 2/3 + 1/3 layout, with a breadcrumb.
3. Table rows for transactions and holdings on wide pages (03, 04, 05, 10–12).
4. Reports (09–11): the side-by-side bars, the one-card donut, the header buttons.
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
