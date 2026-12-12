# iOS app: the phone web UI, rebuilt with native components

Status: in progress. Branch: `feature/ios-app`. Written for a coding agent (Sonnet) to follow step by step, and for a reviewer
to check against staging.

**Goal.** A SwiftUI iPhone app with the same features, figures and wording as the web app, built from native iOS components.
It keeps the Zen colours and serif headings, but need not look like the web where a native control does the job. It is a second client of the existing API. **The server, the
database and the web UI do not change.**

## How to work through this plan

1. Do the steps **in order, one at a time**. Finish a step's **Done when** list before starting the next.
2. Before each step, read every file in its **Read** list in full. The web code and `docs/specs/` are the truth; this
   plan says how to carry them over. If they disagree with this plan, stop and report it.
3. Make one commit per step: `iOS step N: <what>`. Add explicit paths, never `git add -A`. Tick the step in
   [Progress](#progress) in the same commit.
4. Stop at every **GATE** and wait for the owner. Do not push, merge, or open a pull request unless asked: the repository
   is public, so a push publishes the branch.
5. After each step report: what was built, the test output, screenshots, and anything that differs from the web.
   Never say something works if you did not run it.
6. If a step fails twice for the same reason, stop and describe the problem. Do not delete tests, loosen a tolerance or
   change `src/` or `server/` to get past it.

### Progress

- [x] 1 Project scaffold
- [x] 2 Demo server and JSON samples
- [x] 3 Models and API client
- [x] 4 Calculations, part 1 (with golden values)
- [x] 5 Calculations, part 2
- [x] 6 Theme and shared components
- [x] 7 Sign-in and app shell · **GATE A**
- [x] 8 Home
- [x] 9 Accounts
- [x] 10 Transactions: list, filters, detail
- [ ] 11 Transactions: add, manual edits, splits · **GATE B**
- [ ] 12 Investments
- [ ] 13 Reports · **GATE C**
- [ ] 14 Settings
- [ ] 15 Polish and docs
- [ ] 16 Final check on staging · **GATE D**

## Decisions

Already made; do not reopen them while building. The owner can change them.

**Native first (the owner, 2026-12-11).** Use the system component (`Form`, `List`, `Picker`, `Toggle`, `ProgressView`, sheets,
menus, system button styles, `ContentUnavailableView`, Swift Charts) and write a custom one only where there is none. Layout and
controls may differ from the web; what a page shows and what you can do on it must not. This wins over any step below that
names a web measurement or a hand-made control.

The net worth line is unbroken: a day with no recorded balance is passed over, where the web leaves a gap.

| Topic             | Decision                                                                                                                                                                                                       |
| ----------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Platform          | iPhone, iOS 26.0 and later, Swift 6, SwiftUI, Swift Charts. No third-party packages. iPad and Mac come later.                                                                                                  |
| Layout target     | The web UI at phone width: the `max-[760px]:` classes. Where a class has a phone variant, use the phone value.                                                                                                 |
| Tabs              | Native `TabView`: Home, Accounts, Investments, Transactions, Reports. Settings opens from a gear in the navigation bar. The web's **Edit navigation** and **More** are not carried over (iOS shows five tabs). |
| Type              | Instrument Serif (bundled) for titles, big numbers and sentences. The system font replaces Inter, so text follows the phone's text size.                                                                       |
| Money             | `Decimal`, decoded from the API's strings. `Double` only for percentages, returns and chart positions. Split parts use whole cents (`Int`).                                                                    |
| Dates             | `YYYY-MM-DD` strings in a small `Day` type, with UTC calendar maths. "Today" is the phone's local date, as `todayIso()` is in the browser.                                                                     |
| Session           | The app stores the session cookie in the Keychain, one per server address. It never stores the passphrase.                                                                                                     |
| Offline           | No cache on disk. Data lives in memory only. With no connection the app says so and offers Retry.                                                                                                              |
| Addresses allowed | `https://` anywhere, and `http://` for `localhost` and `127.0.0.1` only, so a passphrase never crosses a network unencrypted. A real iPhone uses the Tailscale address (`docs/development/OPERATIONS.md`).     |
| Connecting a bank | Not in this version. **Add an account** and **Reconnect** explain that this is done in the web app and offer to open it. Plaid's iOS SDK is a later project.                                                   |
| Production        | **A Debug build refuses a server whose `/api/health` says `mode: production`.** Only a Release build may use production, and only the owner does that.                                                         |

## Safety rules

- Use only the demo server (step 2) and staging. Never open port 3003 or any production address, not even for a health
  check.
- Never ask for, read, type or store the owner's passphrase. On staging the owner signs in themselves.
- Never log amounts, names, cookies or response bodies. Log event names and status codes only.
- Never commit: a development team id, a real server address, a cookie, a passphrase, anything under `ios/.demo/`, or a
  screenshot of anything but demo or staging data.
- Never create a Plaid Item. Do not call `POST /api/link`, `/api/exchange` or `/api/sandbox-samples` while testing.

## Facts checked while planning

These were tried on 2026-12-11 with Xcode 27.2, XcodeGen 2.46.0 and the iOS 27.2 Simulator:

- XcodeGen plus a local Swift package builds and runs, and `swift test` runs the package's tests on the Mac without a
  Simulator.
- The `.woff` files in `node_modules/@fontsource/instrument-serif` unpack to valid TrueType files that iOS loads as
  `InstrumentSerif-Regular` and `InstrumentSerif-Italic`.
- `http://localhost` works from the Simulator with `NSAllowsLocalNetworking`. The Keychain works with ad-hoc signing
  (`CODE_SIGN_IDENTITY: "-"`); do not build with `CODE_SIGNING_ALLOWED=NO`.
- The API accepts a native client with no `Origin` header, and a `Cookie` header set by hand on an ephemeral `URLSession`.

Things that will trip you up:

- **Cookies ignore the port.** Staging and the demo server are both `localhost`, so a shared cookie store would mix up
  their sessions. That is why the app handles the cookie itself.
- **`.gitignore` ignores every folder named `fixtures/`, in any letter case on this Mac.** Name test data folders
  `TestData`, and run `git status` to see that the files are listed.
- **`/api/overview` is about 2 MB** (3,300 balances, 5,500 holdings). Decode it and compute from it off the main actor.
- Numeric database columns arrive as strings with trailing zeros (`"12840.00000000"`). Counts, ids, `share` and
  `savings_rate` are JSON numbers.
- Demo data is dated by UTC day and the app by local day. In the evening in America the newest demo rows are dated
  tomorrow. The web behaves the same way.
- On staging the web opens on the demo accounts (`dataset = 'simulated'`) and switches to `connected` after a link, an import or a
  new manual account. There is no switch for it in Settings, whatever the specs say. Do the same in the app.
- Spec 05 describes benchmark lines, the (i) panel and a "cash flows from" field. `useAppModel` computes them, but no web page
  shows them today. Port the calculations, not a page for them.
- Staging's demo data was seeded once, weeks ago, so "this month" can be empty there. A fresh demo server has current data.

## Layout

```
ios/
  project.yml              XcodeGen definition (the .xcodeproj is generated, not committed)
  README.md                how to build, run and test
  scripts/                 demo-server.sh, samples.py, fonts.py, icon.swift, test.sh
  MoneyrillKit/            Swift package with no UI, tested with `swift test`
    Sources/MoneyrillKit/
      Models/              one file per area, mirrors src/types.ts
      API/                 APIClient, endpoints, SessionStore
      Calc/                one file per src/lib file, same function names
    Tests/MoneyrillKitTests/TestData/   golden.json and the JSON samples
  App/
    MoneyrillApp.swift
    Model/                 AppModel (the counterpart of useAppModel), per-page models
    Theme/                 Theme.swift, fonts
    Components/            shared views
    Pages/                 Home, Accounts, Investments, Transactions, Reports, Settings, SignIn
  UITests/
tests/ios-golden.ts        writes golden.json from the web's own functions
tests/ios-golden.test.ts   fails when golden.json is out of date
```

Rules for the code: `MoneyrillKit` never imports SwiftUI. Views hold no calculations. Each `Calc` file starts with a comment
naming the file it mirrors. Use `@Observable` models on the main actor and `async`/`await`; do not use Combine.

## From web to native

| Web                                      | Native                                                                              |
| ---------------------------------------- | ----------------------------------------------------------------------------------- |
| Floating pill tab bar                    | `TabView` with `Tab`, tinted sage                                                   |
| Addresses (`/accounts/<id>`)             | A `NavigationStack` per tab with a typed `Route`, so each tab keeps its place       |
| Large serif title and sentence           | The same, at the top of the scroll view; the title moves to the bar while scrolling |
| Bottom sheet or drawer                   | `.sheet` with `.presentationDetents([.medium, .large])`                             |
| Popovers (date range, filters, accounts) | `Menu` for short lists, a sheet for the rest                                        |
| Date picker                              | `DatePicker` (graphical) bound to a `Day`                                           |
| Category select                          | A searchable, grouped list in a sheet                                               |
| Segmented ranges                         | `Picker` with the segmented style                                                   |
| Recharts                                 | Swift Charts, with `chartXSelection` for the figure under a finger                  |
| Hover tooltip                            | Drag on the chart, with a light haptic on each new point                            |
| Load more / infinite paging              | Load the next page when the last row appears                                        |
| Reload                                   | Pull to refresh. It rereads the API; it does **not** start a bank sync              |
| `window.confirm`                         | `confirmationDialog`                                                                |
| Toast                                    | A short banner that also posts an accessibility announcement                        |
| Download link                            | `ShareLink` or `fileExporter`                                                       |
| File input                               | `fileImporter`                                                                      |
| `localStorage`                           | `UserDefaults`, with the key names used by the web                                  |

---

## Step 1 · Project scaffold

**Read:** `CLAUDE.md`, `CONTRIBUTING.md`, `.gitignore`, `.dockerignore`, `.prettierignore`, `eslint.config.js`.

**Build:**

1. `ios/project.yml` with a `Moneyrill` app target (iPhone only, portrait, iOS 26.0, Swift 6), a `MoneyrillUITests` target and
   the local package. Put in `Info.plist` properties: `UILaunchScreen`, `UIAppFonts` (the two serif files),
   `NSAppTransportSecurity: {NSAllowsLocalNetworking: true}`. Bundle id `org.example.moneyrill`, read from an xcconfig that
   optionally includes the ignored `ios/Local.xcconfig`, where the owner sets their own id and team.
2. `ios/MoneyrillKit/Package.swift` (platforms iOS 26 and macOS 26, test data as resources) with one placeholder test.
3. `ios/scripts/fonts.py`: Python standard library only, unpacks the two `instrument-serif-latin-400-*.woff` files to TTF.
   A WOFF 1 file is a TrueType file whose tables are each zlib-compressed. Commit the two TTF files and the font's
   `LICENSE` beside them.
4. An app icon from `docs/design/logo/icon.svg` at 1024px, with no transparency and no rounded corners.
5. `ios/scripts/test.sh`: `swift test` in the package, `xcodegen generate`, build for the Simulator, then the UI tests when
   called with `--ui`.
6. Add to `.gitignore`: `ios/*.xcodeproj/`, `ios/Generated/`, `ios/build/`, `ios/.demo/`, `ios/Local.xcconfig`, `.build/`. Add `ios` to
   `.dockerignore`. Add `ios/MoneyrillKit/Tests` to `.prettierignore`.

**Done when:** `./ios/scripts/test.sh` passes; the app opens in the Simulator showing the wordmark `money` + italic `rill` in
the serif; `npm run check` passes; `git status` shows no generated files.

## Step 2 · Demo server and JSON samples

**Read:** `scripts/integration.sh`, the start of `tests/integration.ts`, `server/db/seed.ts` (the function comments).

**Build:** `ios/scripts/demo-server.sh start|stop|reset`, modelled on `scripts/integration.sh`:

- Containers, network and image named `moneyrill-iosdemo-*`. The app is published on `127.0.0.1:3012` only; the database is not
  published. `APP_ENV=staging`, `PLAID_ENV=sandbox`, `MARKET_DATA=off`.
- On first start it makes a random throwaway passphrase, calls `POST /api/auth/setup`, and writes the passphrase to
  `ios/.demo/passphrase` (mode 600). It never prints it.
- `stop` removes everything it created and nothing else.

`ios/scripts/samples.py` signs in to the demo server and saves one response per endpoint to `TestData/samples/`: auth status,
health, overview, transactions (one page with a split, a pending row and a brokerage row; one with a cursor), categories,
rules, both reports, cash flows, sync schedule. Create one rule and one manual transaction first, so those shapes are
covered. Trim the overview to about 60 days so the file stays small. The seed data is made up, so it is safe to commit.

**Done when:** `start`, `reset` and `stop` work twice in a row; the samples are committed and contain no cookie or
passphrase; staging was not touched (`docker ps` shows the same staging containers as before).

## Step 3 · Models and API client

**Read:** `src/types.ts`, `src/api.ts`, `server/routes/*.ts`, `server/lib/schemas.ts`, `server/auth/service.ts`, `src/lib/rules.ts`,
`server/services/rules.ts`, `server/services/sync-schedule.ts`.

**Build:**

1. `Codable`, `Sendable` models for every response in `TestData/samples/`. Use the API's field names through `CodingKeys`.
   Decode money with a `Money` helper that turns a string into `Decimal` using the `en_US_POSIX` locale and never passes
   through `Double`. Use enums with an `unknown` case for `kind`, `source` and `activity`, so a new value does not fail the whole
   response.
2. `actor APIClient` with `get`, `post`, `put`, `patch`, `delete`:
   - an ephemeral `URLSession` with `httpCookieStorage = nil`, `httpShouldSetCookies = false`, `urlCache = nil`;
   - reads `sw_session` from `Set-Cookie`, keeps it in the `SessionStore`, and sends it as a `Cookie` header;
   - turns an error body `{error}` into `APIError(message, status)` and shows the server's text unchanged;
   - reports a 401 from any endpoint except `auth/login` and `auth/passphrase` as "signed out";
   - encodes ids in paths so that `/`, `:` and spaces survive, like `encodeURIComponent`;
   - refuses redirects to another host, so the cookie can never leave the chosen server.
3. `SessionStore`: Keychain, keyed by scheme, host and port, `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`. Signing out deletes it.
   Keep it behind a protocol so tests use memory.
4. `ServerAddress`: validates and normalises an address by the rules in [Decisions](#decisions). Tests must cover: `https` accepted;
   `http` refused except for localhost; a path, query or user name refused; a Debug build refusing a production server.
5. A typed function per endpoint. Request bodies must match the strict schemas: send only the fields a schema lists, and
   send an explicit `null` where it means something (`date: null`, `category_id: null`).

**Done when:** every sample decodes; tests cover the 401 rule, error text, the cookie (set, replaced, cleared, separate per
port) and id encoding using a stub `URLProtocol`; a test that runs only when the demo server is up signs in and reads every
GET endpoint.

## Step 4 · Calculations, part 1

The web computes many figures in the browser, so the app needs the same functions. **Golden values** prove they match: the
web's own TypeScript functions produce the expected answers and the Swift tests compare against them.

**Read:** `src/lib/{calendar,format,periods,accounts,history,summary,homeLayout,reportDates}.ts` and their tests in `tests/`.

**Build:**

1. `tests/ios-golden.ts`: imports the functions from `src/lib`, runs them on made-up inputs and writes `golden.json` as
   `{function: [{input, output}]}`. Reuse the inputs of the existing tests. Add a `--check` mode, and `tests/ios-golden.test.ts`
   that fails with "run `npx tsx tests/ios-golden.ts`" when the file is out of date. From then on a change to the web's
   calculations cannot leave the app behind unnoticed. Use fixed dates; never the current date.
2. `Calc/` ports of those files, with the same function names. Also include the theme colours in `golden.json`, parsed from
   `src/theme.css`, for step 6.
3. Swift tests that loop over `golden.json`. Text, dates and money must match exactly; percentages and returns within `1e-9`
   relative.

**Watch out for:**

- `Intl.NumberFormat` rounds halves away from zero; `NumberFormatter` and `String(format:)` do not. Set the rounding mode and
  include halves (`0.125`, `2.675`, `-0.5`) in the golden inputs.
- Formats are always `en_US` and US dollars, whatever the phone's region.
- The minus sign is `−` (U+2212) in some places and `-` in others. Copy each place exactly.
- Private mode: in the web it is a global flag. In Swift pass it in (`MoneyFormat(isPrivate:)`) so the views update.
- `setUTCMonth` overflows: one month before March 31 is March 3 in the web. Keep that behaviour; the golden values will show
  it.

**Done when:** every exported function in those files has golden cases and passes; `npm run check` passes; changing one
expected value by hand makes both the Swift tests and `--check` fail (try it, then undo it).

## Step 5 · Calculations, part 2

**Read:** `src/lib/{holdings,performance,reports,spendingCompare,splits,transactions,rules}.ts`, their tests,
`docs/specs/05-investments.md`, and `src/state/useAppModel.ts` in full.

**Build:** the same way as step 4, for these files. Then `Calc/Derived.swift`: a pure function from (overview, cash flows, page,
range, search, picked accounts, dataset) to everything `useAppModel` derives: visible and included accounts, net worth,
change, chart, portfolio, return, benchmarks, allocation and positions. Give it golden cases for each range, including `1W` and
a custom range that ends in the past.

**Watch out for:** `null` is not zero (a missing balance is a gap in a chart, not a drop); excluded accounts and non-USD
accounts never count; sorting must be stable; `localeCompare` is not `<`; the institution colour hash uses unsigned 32-bit
wrap-around on UTF-16 units.

**Done when:** all golden cases pass; `Derived` for the full demo overview takes under 100 ms in a release build.

## Step 6 · Theme and shared components

**Read:** `src/theme.css`, `src/app.css`, `docs/specs/00-principles.md` (Look and feel), `src/components/{common,HomeParts,Words,HeroRange,DatePicker}.tsx`,
`src/components/ui/*.tsx`, and every picture in `docs/screenshots/mobile-*` and `docs/design/zen/mobile-*`.

**Build:**

1. `Theme.swift`: every variable in `theme.css` with its light and dark value, including the 12 category colours. **No colour may
   be written anywhere else.** A test compares them with the colours in `golden.json`.
2. Text styles that scale with the phone's text size: page title 44, sentence 19, hero 64 (44 when masked), card sentence, eyebrow,
   body. Amounts use `.monospacedDigit()`.
3. Components: `ZenCard` (a titled group on the theme surface), `PageHeading`, `SentenceView` (from `Sentence` parts: `money`, `figure` in
   italic sage, `warn` in clay), `Pill`, `RangePicker` (a segmented `Picker`), `Meter` (a `ProgressView`), `Figures`, `TrendLabel`, `Badge`, `EmojiCircle`, `InstitutionCircle`,
   `AmountText`, `LineAreaChart`, `EmptyNote` (a `ContentUnavailableView`), `ErrorBanner`, `LoadingView`.
4. A Debug-only gallery page showing every component in light, dark and Private mode.

**Done when:** the colour test passes; gallery screenshots in light and dark sit beside the mockups in your report; nothing
overlaps or cuts off at the largest accessibility text size.

## Step 7 · Sign-in and app shell

**Read:** `docs/specs/09-settings-navigation-and-private-mode.md`, `src/App.tsx`, `src/components/{LoginPage,PassphraseFields,Topbar,PrivateButton,ErrorAlert,Toast,Footer}.tsx`,
`src/state/theme.ts`.

**Build:**

1. **Server** screen, shown first when none is saved: one address field and a **Connect** button that checks `/api/health`. A Debug
   build fills in `http://localhost:3002`; a Release build starts empty. Say plainly why an address is refused.
2. **Sign-in**: the passphrase in a `SecureField` with AutoFill, the server's error text including the lockout, and the version line.
   When `configured` is false show **Create a passphrase** with the web's rules. Clear the field after use.
3. **Shell**: five tabs, a `NavigationStack` each, the gear for Settings, the eye for Private mode, and the `STAGING` badge whenever
   the server is not production.
4. `AppModel`: loads the overview and then the cash flows. A cash-flow failure keeps the page and falls back to value change. Tasks
   cancel properly, and an older answer never replaces a newer one. Any 401 returns to sign-in and clears the data in memory.
5. Private mode and appearance (Match device, Light, Dark) are saved under `moneyrill.private` and `moneyrill.theme`.
6. Cover the app with a plain branded view while it is inactive, so amounts do not appear in the app switcher.

**Done when:** UI tests against the demo server pass for: wrong passphrase, sign in, relaunch still signed in, sign out, the
server being down with Retry, and Private mode surviving a relaunch. Pass the throwaway passphrase to the test runner with
`TEST_RUNNER_DEMO_PASSPHRASE`, read from `ios/.demo/passphrase`.

### GATE A

The owner signs in to staging in the Simulator themselves, and looks at the sign-in page, the shell and the components. Wait
for their go-ahead.

## Step 8 · Home

**Read:** `docs/specs/08-home-and-headings.md`, `src/components/{HomeTab,HomeParts,HeroRange,SpendingTrend,CustomizeHome,PageHeading}.tsx`.

**Build:** the greeting line; the hero with muted cents; the change pill; ranges `1W 1M 3M YTD 1Y All` and **Custom** in a sheet with
the web's shortcuts and validation; the edge-to-edge chart that the first card overlaps by 44pt; all seven cards with their
links and empty states; the Spending trend with its five comparisons; **Customize Home** as a list with switches and drag to
reorder, stored as `moneyrill.home` in the same JSON shape. A category row opens its report, and a transaction row its detail, once
those pages exist; until then leave the row without an action.

**Done when:** all acceptance checks in spec 08 that apply to a phone have a test; UI tests cover each range, a custom range,
hiding and reordering a card and a relaunch; Private mode shows no amount anywhere on the page.

## Step 9 · Accounts

**Read:** `docs/specs/04-accounts-and-net-worth.md`, `src/components/{AccountsTab,AccountPage,HoldingsEditor,HoldingsTable}.tsx`.

**Build:** the net worth card; the four groups with fold, search and sort; account rows with their exact status words; the account
page with balance, chart, range, transactions or holdings, summary and connection status; **Include in net worth**; editing a
manual balance; typing in holdings where the web allows it. The balance form and holdings editor are unavailable in Private mode.

**Done when:** tests cover the group order, every status text, an excluded account changing the totals, and the rules for when a
balance or holdings can be edited. A UI test turns an account off and on and sees net worth change and return.

## Step 10 · Transactions: list, filters, detail

**Read:** `docs/specs/06-transactions-and-categories.md`, `src/components/{TransactionsTab,TransactionGroups,TransactionDrawer}.tsx`,
`src/state/{useTransactions,useCategories}.ts`.

**Build:** day cards with day totals; paging by cursor; search with the same 250 ms delay; filters in a sheet (When, Accounts by
bank, Categories, **Show investment accounts**, off on every visit) with the number picked on the button; the detail sheet
with category, date, notes, **Reset to bank date**, the copy button and the merchant link; pending and brokerage rows with the
web's limits. Add one native extra: a swipe on a row opens the category picker, only where the category can be edited.

Save notes when the field loses focus **and** when the sheet closes. If a save fails, keep the typed text and show the error; never
show "Saved" before the server answers.

**Done when:** tests cover day totals with and without investment rows, every row label, paging with no duplicates, a stale
search answer being ignored, and a failed save. UI tests change a category, a date and a note, relaunch, and find them saved.

**Carried forward:** until Reports has its merchant page, **View N transactions** lists that merchant's transactions inside the
detail sheet (`MerchantTransactions`). Point it at the merchant report when that page is built.

## Step 11 · Transactions: add, manual edits, splits

**Read:** `src/components/{AddTransactionModal,ManualFields,SplitEditor}.tsx`, `src/lib/splits.ts`, the Splits section of spec 06.

**Build:** the round add button and its form; editing and deleting your own transactions, with a confirmation; the split editor with
2 to 20 parts, split evenly, date spacing, the amount left to assign, and removing a split. Adding and splitting are off in
Private mode. Disable a button while its request runs, so a double tap cannot add a transaction twice.

**Done when:** tests cover the exact request bodies, money in and money out, cents that do not divide evenly, and the reasons a split
cannot be saved. A UI test adds a transaction, splits it three ways, removes the split and deletes it.

### GATE B

The owner compares Home, Accounts and Transactions with the web app on staging. Wait for their go-ahead.

## Step 12 · Investments

**Read:** `docs/specs/05-investments.md`, `src/components/{InvestmentsTab,PortfolioCard,AllocationCard,HoldingsTable,SecurityDrawer}.tsx`,
`tests/ui/{investments,return,account-picker}.test.tsx`.

**Build:** the value card with return, gain and contributed; the "Counted from" line with its reasons; the account picker; the chart;
allocation by asset class, account and security; holdings as rows (name and shares on the left, value and change on the right)
with a sort menu; **Export CSV**; the security detail sheet. Build what the page shows today. If spec 05 describes something the
web code does not have, follow the code and say so in your report.

**Done when:** the same demo data gives the same return, gain, contributed and allocation as the web for every range; picking one
account switches the wording to "value change" and hides Contributed; Private mode hides dollars and shares but keeps
percentages and public prices.

## Step 13 · Reports

**Read:** `docs/specs/07-reports.md`, `src/components/ReportsTab.tsx`, everything in `src/components/reports/`, `src/state/useReport.ts`.

**Build:** the Cash flow, Spending and Income pills over one shared date range and filter; the bar chart with a tappable period and
the interval menu; the four totals; both breakdowns with **Show all**; the donut (`SectorMark`) and its legend; the category and
merchant history pages with the average line; the summaries; the CSV files through `ShareLink`. Opening Reports returns to the last
report page over its default range. Now connect the links left open in steps 8 and 10.

**Done when:** tests cover request parameters for each date choice, an unfinished period, negative categories, "Everything else" and
the CSV cells; a UI test goes Home → category → transaction → edit category, and sees the report follow the change.

### GATE C

The owner compares Investments and Reports with the web app on staging. Wait for their go-ahead.

## Step 14 · Settings

**Read:** `docs/specs/09-settings-navigation-and-private-mode.md`, `src/components/{SettingsTab,SettingsPages,CategoriesCard,EmojiPicker,RulesPage,MonarchImportCard,DisplayPage,SignInPage,ImportModal,DisconnectModal,ManualAccountModal}.tsx`.

**Build**, one commit for each:

1. The list, **Display** (appearance, Customize Home) and **Sign-in** (change the passphrase; keep the new
   cookie the server returns). Add the server address and **Sign out**.
2. **Categories**: groups, create, rename, move, delete. For icons use the emoji keyboard plus the web's suggestions.
3. **Rules**: the list as sentences, reorder, the editor, the preview with skip reasons, and delete with revert.
4. **Sync settings & activity** and **Connections**: statuses, sync now, disconnect with its confirmation. **Add an account** and
   **Reconnect** follow [Decisions](#decisions).
5. **Data**: export JSON and CSV, import a JSON archive, the Monarch import with its dry-run summary, and add a manual account. Write an
   export to a temporary file, and delete it after sharing.

**Done when:** every page in the web's Settings is present or listed in `ios/README.md` as left out on purpose; tests cover the request
bodies and confirmations. Test the imports and disconnect on the demo server or with stubs, never on staging.

## Step 15 · Polish and docs

1. **Accessibility:** VoiceOver labels on every control and a spoken summary for every chart; amounts read as amounts; largest text
   size; Reduce Motion; 44pt touch targets; 4.5:1 contrast.
2. **Speed:** smooth scrolling with 500 transactions; no work over 16 ms on the main thread while scrolling; no page rebuilds when nothing
   changed.
3. **Parity:** a table in `ios/README.md` listing every web feature as same, native variant, or left out and why.
4. **Docs:** add `docs/specs/11-ios-app.md` with acceptance checks, and list it in `docs/specs/README.md`. Update `README.md`,
   `docs/development/DEVELOPMENT.md`, `TODO.md` and `CHANGELOG.md`.

**Done when:** `npm run check` and `./ios/scripts/test.sh --ui` pass from a clean checkout; `./scripts/scan-secrets.sh` finds nothing.

## Step 16 · Final check on staging

Done by the reviewer, not by the agent that wrote the code. The app and the web read the same staging server, so the same
account, range and filter must give the **same text**.

**Set-up.** The owner signs in twice: in the Simulator app and in the browser at `http://localhost:3002`. Use the same dataset, light
theme and a phone-width browser window.

| Check           | Compare between web and app                                                                              |
| --------------- | -------------------------------------------------------------------------------------------------------- |
| Home            | Net worth, pill and chart ends for every range and one custom range; each card's sentence and figures    |
| Accounts        | Totals, group changes, order; one bank account, one card and one investment account page                 |
| Transactions    | The first 50 rows, day totals, each filter alone, two filters together, one search                       |
| Investments     | Value, return, gain, contributed and "Counted from" for every range; all three allocations; one security |
| Reports         | All three reports for This year, Last month and All time; one category page; one merchant page           |
| Both directions | Change a category in the app and see it on the web, then change it back on the web and see it in the app |
| Private mode    | Every page: no amount or share count visible, VoiceOver labels included                                  |
| Looks           | Light and dark screenshots of each page beside the web at phone width                                    |
| Trouble         | Stop the **demo server** (never staging) during a load and during a save; expire a session               |

Staging holds fake data, but put back every change made while testing. Report each row as pass or fail with what was seen.

### GATE D

1. The owner looks at the result on staging.
2. Only after their approval: rebase on `origin/main`, push, run `./scripts/ship.sh --stage-only` and follow the repository's merge rules.
3. The owner installs a Release build on their own iPhone, with their own Apple account, and connects over Tailscale. With a free Apple
   account the app must be reinstalled every 7 days.

## Later, not in this plan

Plaid's iOS SDK · Face ID lock · widgets · notifications · an offline copy · iPad and Mac layouts · App Store.
