# Developing Moneyrill

Code layout, checks and database migrations. How to contribute is in [CONTRIBUTING.md](../../CONTRIBUTING.md).

## Styling

Every page is styled with Tailwind CSS v4 and shadcn/ui-style components; there is no hand-written stylesheet. `src/web/app.css` loads Tailwind (its reset and utilities) and a few base rules; `src/web/theme.css` holds every colour as a CSS variable with a dark and a light value (add a colour there, in both). The shadcn colour names (`bg-card`, `text-muted-foreground`, `border-border`, `text-positive`, ...) point at those variables, so a colour is changed in one place. The building blocks are in `src/web/components/ui/` (card, button, badge, segmented, input, select, table, popover, dialog and drawer, form pieces); small phone-specific rules are `max-[760px]:` classes next to the markup. A few plain class names (`txn-day-head`, `holdings-card`, `env-strip`, ...) carry no styles; tests select on them.

## Development checks

```sh
./scripts/verify.sh   # the local gate: picks the checks below that a committed change needs (--plan lists them)
npm run check      # format, lint, typecheck, unit and UI tests
npm run format     # fix formatting
npm run test:ui    # UI tests only (Vitest + React Testing Library)
npm run test:go    # server tests (needs Go); TEST_DATABASE_URL adds those that need a (disposable!) database
./scripts/integration.sh   # all server tests and the API test, on a disposable PostgreSQL and on SQLite (needs Go and Docker)
```

For UI work, `npm run dev` serves the UI and passes `/api` to a server on port 3002: staging, or `npm start` with a `DATABASE_URL`. The server is Go ([`src/server/README.md`](../../src/server/README.md)); Node is needed only to build and test the UI.

`npm install` enables a pre-commit hook (`.githooks/pre-commit`) that runs `npm run check`; skip it only in an emergency with `git commit --no-verify`. What `verify.sh` runs for which files is in [CONTRIBUTING.md](../../CONTRIBUTING.md#3-verify-and-try-it). GitHub Actions runs on every pushed branch and on `main`: `ci.yml` the same checks, the server and API integration tests against a throwaway PostgreSQL service, and the secret scan; `apps.yml` the Mac and iPhone apps when they are touched. Neither receives Plaid credentials.

## Workflow: branch → verify → merge → release

`main` only receives commits that passed the local gate, and production only runs what is on `main`. The full steps are in [CONTRIBUTING.md](../../CONTRIBUTING.md):

```sh
./scripts/branch.sh name              # start from the latest main
./scripts/verify.sh                   # local gate: the checks this change needs, side by side
./scripts/ship.sh --stage-only        # when there is something to see: try it on staging (works on a pushed branch)
./scripts/pr.sh "Title"               # push + open the pull request
./scripts/merge-pr.sh 12              # squash-merge a commit that passed verify.sh (--wait: wait for CI), back to updated main
```

Then release, when its owner asks, by where the installation runs:

- **Mac app:** `src/app/scripts/install-local.sh` builds it, tries it on a copy of the data, and only then replaces the one in /Applications. The way back is in [Running the Mac app](../running/mac-app.md#installing-on-this-mac).
- **Docker:** `./scripts/ship.sh` ([how](../running/docker.md#releasing-a-docker-installation-scriptsshipsh)). Not while the Mac app holds the data ([From Docker to the Mac app](../running/mac-app.md#from-docker-to-the-mac-app)).

Hooks enforce it locally (no commits or pushes on `main`); GitHub branch protection can enforce it remotely (`python3 scripts/gh.py protection` says whether it is on).

## Database migrations

Schema changes are numbered SQL files, in `src/server/migrations-sqlite/` (what installations run) and with the same columns in `src/server/migrations/` (PostgreSQL, until it is retired; a test compares the two). On start-up each file that has not been applied runs once, inside a transaction, and is recorded in `schema_migrations` with a checksum. Rules:

- Never edit a migration that has been applied (the app refuses to start if its checksum changed); add a new numbered file instead.
- Keep migrations additive and backward compatible so going back to the previous image (`./scripts/rollback.sh`) or the previous Mac app stays safe. Dropping or renaming a column needs a deliberate backup/restore plan.
- Try it on made-up data first: Docker staging, or a copy of the Mac app on its own data. The Mac app applies migrations as soon as a new version starts, after an encrypted backup.

## Source and checks

- `docs/specs/`: the specification of each feature, starting with `01-data-contract.md` (tested Plaid format notes)
- `src/server/cmd/moneyrill-server/`: start-up; `src/server/internal/`: the server's packages ([what is where](../../src/server/README.md#what-is-where)); `src/server/migrations-sqlite/` and `src/server/migrations/`: the numbered SQL files
- `src/web/`: `App.tsx`, `state/` (model hook and context), `components/`, `lib/` (pure, unit-tested logic)

All saved views/manual updates work offline after installation. New syncs and Link need internet. Remote hosting and multi-user authentication are not planned; other devices connect through Tailscale.

Plaid references: [update mode](https://plaid.com/docs/link/update-mode/), [Item removal](https://plaid.com/docs/api/items/#itemremove), [OAuth redirects](https://plaid.com/docs/link/oauth/).

## Mac and iPhone apps

The apps are in [`src/app/macOS/`](../../src/app/macOS/README.md) and [`src/app/iOS/`](../../src/app/iOS/README.md), with their own build and test commands there. They share
their screens (`src/app/Shared`) and `src/app/MoneyrillKit`, and the Mac app carries the Go server. `npm run check` builds neither; `verify.sh` does when
a change touches them, with the launch and sign-in UI tests (`./src/app/scripts/test.sh --smoke`). Run all of them, `./src/app/scripts/test.sh --ui`,
after a larger change to the screens. After changing a calculation in `src/web/lib`, write the golden values the Swift tests compare with
again (`tests/ios-golden.ts`), and after an API change the sample answers (`src/app/scripts/samples.py`).
