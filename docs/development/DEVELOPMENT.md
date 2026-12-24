# Developing Moneyrill

Code layout, checks and database migrations. How to contribute is in [CONTRIBUTING.md](../../CONTRIBUTING.md).

## Styling

Every page is styled with Tailwind CSS v4 and shadcn/ui-style components; there is no hand-written stylesheet. `src/app.css` loads Tailwind (its reset and utilities) and a few base rules; `src/theme.css` holds every colour as a CSS variable with a dark and a light value (add a colour there, in both). The shadcn colour names (`bg-card`, `text-muted-foreground`, `border-border`, `text-positive`, ...) point at those variables, so a colour is changed in one place. The building blocks are in `src/components/ui/` (card, button, badge, segmented, input, select, table, popover, dialog and drawer, form pieces); small phone-specific rules are `max-[760px]:` classes next to the markup. A few plain class names (`txn-day-head`, `holdings-card`, `env-strip`, ...) carry no styles; tests select on them.

## Development checks

```sh
./scripts/verify.sh   # the local gate: picks the checks below that a committed change needs (--plan lists them)
npm run check      # format, lint, typecheck, unit and UI tests
npm run format     # fix formatting
npm run test:ui    # UI tests only (Vitest + React Testing Library)
npm run test:go    # server tests (needs Go); TEST_DATABASE_URL adds those that need a (disposable!) database
./scripts/integration.sh   # all server tests and the API test, on a disposable PostgreSQL and on SQLite (needs Go and Docker)
```

For UI work, `npm run dev` serves the UI and passes `/api` to a server on port 3002: staging, or `npm start` with a `DATABASE_URL`. The server is Go ([`server-go/README.md`](../../server-go/README.md)); Node is needed only to build and test the UI.

`npm install` enables a pre-commit hook (`.githooks/pre-commit`) that runs `npm run check`; skip it only in an emergency with `git commit --no-verify`. What `verify.sh` runs for which files is in [CONTRIBUTING.md](../../CONTRIBUTING.md#3-verify-and-try-it). GitHub Actions runs on every pushed branch and on `main`: `ci.yml` the same checks, the server and API integration tests against a throwaway PostgreSQL service, and the secret scan; `apps.yml` the Mac and iPhone apps when they are touched. Neither receives Plaid credentials.

## Database migrations

Schema changes are numbered SQL files, in `server-go/migrations-sqlite/` (what installations run) and with the same columns in `server-go/migrations/` (PostgreSQL, until it is retired; a test compares the two). On start-up each file that has not been applied runs once, inside a transaction, and is recorded in `schema_migrations` with a checksum. Rules:

- Never edit a migration that has been applied (the app refuses to start if its checksum changed); add a new numbered file instead.
- Keep migrations additive and backward compatible so going back to the previous image (`./scripts/rollback.sh`) or the previous Mac app stays safe. Dropping or renaming a column needs a deliberate backup/restore plan.
- Try it on made-up data first: Docker staging, or a copy of the Mac app on its own data. The Mac app applies migrations as soon as a new version starts, after an encrypted backup.

## Source and checks

- `docs/specs/`: the specification of each feature, starting with `01-data-contract.md` (tested Plaid format notes)
- `server-go/cmd/moneyrill-server/`: start-up; `server-go/internal/`: the server's packages ([what is where](../../server-go/README.md#what-is-where)); `server-go/migrations-sqlite/` and `server-go/migrations/`: the numbered SQL files
- `src/`: `App.tsx`, `state/` (model hook and context), `components/`, `lib/` (pure, unit-tested logic)

All saved views/manual updates work offline after installation. New syncs and Link need internet. Remote hosting and multi-user authentication are not planned; other devices connect through Tailscale.

Plaid references: [update mode](https://plaid.com/docs/link/update-mode/), [Item removal](https://plaid.com/docs/api/items/#itemremove), [OAuth redirects](https://plaid.com/docs/link/oauth/).

## Mac and iPhone apps

The apps are in [`macos/`](../../macos/README.md) and [`ios/`](../../ios/README.md), with their own build and test commands there. They share
their screens (`ios/App`) and `ios/MoneyrillKit`, and the Mac app carries the Go server. `npm run check` builds neither; `verify.sh` does when
a change touches them, with the launch and sign-in UI tests (`./ios/scripts/test.sh --smoke`). Run all of them, `./ios/scripts/test.sh --ui`,
after a larger change to the screens. After changing a calculation in `src/lib`, write the golden values the Swift tests compare with
again (`tests/ios-golden.ts`), and after an API change the sample answers (`ios/scripts/samples.py`).
