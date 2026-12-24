// Golden values for the iOS app's Calc/Derived.swift: the real useAppModel, run on made-up data, for a list of
// choices. After changing what it derives:  UPDATE_IOS_GOLDEN=1 npx vitest run tests/ui/ios-derived.test.tsx
// @vitest-environment jsdom
import { describe, expect, it, vi } from 'vitest';
import { act, renderHook, waitFor } from '@testing-library/react';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { useAppModel } from '../../src/web/state/useAppModel.ts';
import { navigate } from '../../src/web/state/router.ts';
import { addDays } from '../../src/web/lib/calendar.ts';

const folder = resolve(process.cwd(), 'src/app/MoneyrillKit/Tests/MoneyrillKitTests/TestData');

const account = (id: string, kind: string, source: string, balance: string | null, extra = {}) => ({
  id,
  connection_id: null,
  name: `Made-up ${id}`,
  institution: id.startsWith('broker') ? 'Northwind Invest' : 'Example Bank',
  kind,
  currency: 'USD',
  mask: '1111',
  included: true,
  source,
  last_synced: null,
  last_error: null,
  provider_as_of: null,
  holdings_as_of: null,
  balance,
  balance_adjustment: null,
  balance_date: '2026-10-03',
  provenance: source,
  ...extra,
});

const accounts = [
  account('checking', 'cash', 'simulated', '4210.55000000'),
  account('savings', 'cash', 'simulated', '15000.00000000', { included: false }),
  account('card', 'credit', 'simulated', '812.40000000'),
  account('loan', 'loan', 'simulated', null),
  account('broker-a', 'investment', 'simulated', '52000.00000000'),
  account('broker-b', 'investment', 'simulated', '8100.00000000'),
  account('euro', 'cash', 'simulated', '999.00000000', { currency: 'EUR' }),
  account('wallet', 'cash', 'manual', '75.00000000'),
  account('broker-c', 'investment', 'plaid_sandbox', '3000.00000000'),
];

// Every 11 days; broker-b joins late and the card has a gap with no balance.
const balances = accounts.flatMap((a, n) =>
  Array.from({ length: 60 }, (_, i) => ({ date: addDays('2025-01-07', i * 11), i }))
    .filter(({ i }) => a.id !== 'broker-b' || i >= 40)
    .map(({ date, i }) => ({
      account_id: a.id,
      date,
      current_balance:
        a.id === 'card' && i === 55
          ? null
          : (1000 * (n + 1) + ((i * 37 * (n + 3)) % 900) + i * 20 * (n % 3)).toFixed(8),
      provenance: a.source,
    })),
);

const holding = (account_id: string, security_id: string, date: string, quantity: number) => ({
  account_id,
  security_id,
  date,
  quantity: quantity.toFixed(8),
  price: (security_id === '1' ? 100 : 40).toFixed(8),
  value: (quantity * (security_id === '1' ? 100 : 40)).toFixed(8),
  cost_basis: security_id === '1' ? '900.00000000' : null,
  symbol: security_id === '1' ? 'AAA' : 'BBB',
  name: `Made-up fund ${security_id}`,
  asset_class: security_id === '1' ? 'Equities' : 'Bonds',
  provenance: 'simulated',
});
const holdings = ['2026-01-05', '2026-08-01', '2026-10-03'].flatMap((date, i) => [
  holding('broker-a', '1', date, 100 + i),
  holding('broker-a', '2', date, 50),
  holding('broker-b', '1', date, 7 + i),
]);

const overview = {
  accounts,
  balances,
  holdings,
  prices: ['2026-09-01', '2026-09-20', '2026-10-02'].map((date, i) => ({
    symbol: 'AAA',
    date,
    close: (98 + i * 3).toFixed(8),
  })),
  benchmarks: ['SPY', 'US large cap'].flatMap((symbol, s) =>
    Array.from({ length: 80 }, (_, i) => ({
      symbol,
      date: addDays('2025-01-03', i * 8),
      level: String(100 + i + ((i * (s + 3)) % 7)),
      provenance: 'simulated',
    })),
  ),
  connections: [],
  runs: [],
  netWorth: [] as { date: string; net_worth: string }[],
  mode: 'sandbox',
  environment: 'sandbox',
  hasSandboxKeys: false,
  hasPlaidKeys: false,
};
const imported = {
  ...overview,
  netWorth: Array.from({ length: 30 }, (_, i) => ({
    date: addDays('2025-12-01', i * 10),
    net_worth: (50000 + i * 111.11).toFixed(2),
  })),
};
const cashFlows = {
  flows: [
    { date: '2026-03-15', amount: '2500.00' },
    { date: '2026-09-10', amount: '-400.50' },
  ],
  from: '2025-06-01',
  auto_from: '2025-06-01',
  override: null,
};

type Choices = Record<string, unknown>;
const pages: Record<string, string> = {
  home: '/',
  accounts: '/accounts',
  investments: '/investments',
};
const periodKey: Record<string, string> = {
  home: 'homePeriod',
  accounts: 'period',
  investments: 'investmentPeriod',
};

const ranges = ['1W', '1M', '3M', '6M', 'YTD', '1Y', 'ALL'];
const scenarios: Choices[] = [
  ...['home', 'accounts', 'investments'].flatMap((page) =>
    ranges.map((r) => ({ page, [periodKey[page]]: r })),
  ),
  // custom: ending today, ending in the past, starting between snapshots, before any history
  ...[
    { from: '2026-08-01', to: '2026-10-03' },
    { from: '2026-02-01', to: '2026-04-30' },
    { from: '2026-07-04', to: '2026-07-05' },
    { from: '2024-01-01', to: '2024-02-01' },
  ].map((customRange) => ({ page: 'home', homePeriod: 'CUSTOM', customRange })),
  { page: 'accounts', search: 'example' },
  { page: 'accounts', search: 'card' },
  { page: 'home', dataset: 'connected' },
  { page: 'investments', dataset: 'connected' },
  { page: 'investments', selected: ['broker-b'] },
  { page: 'investments', selected: ['gone'] },
  { page: 'investments', openSecurity: 'AAA', allocation: 'account' },
  {
    page: 'investments',
    holdingSort: { key: 'symbol', dir: 'asc' },
    allocation: 'security',
    openSecurity: 'BBB',
  },
];

const worlds = [
  { name: 'demo', overview, cashFlows, scenarios },
  { name: 'no cash flows', overview, cashFlows: null, scenarios: [{ page: 'investments' }] },
  {
    name: 'imported totals',
    overview: imported,
    cashFlows,
    scenarios: [
      { page: 'home', homePeriod: '3M' },
      { page: 'accounts', search: 'bank' },
    ],
  },
  {
    name: 'production',
    overview: { ...overview, mode: 'production' },
    cashFlows,
    scenarios: [{ page: 'home', homePeriod: '1Y' }],
  },
];

const ids = (list: { id: string }[]) => list.map((a) => a.id);
const position = (p: any) => ({
  security_id: p.security_id,
  quantity: p.quantity,
  price: p.price,
  value: p.value,
  cost_basis: p.cost_basis,
  change: p.change,
});

function derived(m: ReturnType<typeof useAppModel>) {
  return {
    base: ids(m.base),
    accounts: ids(m.accounts),
    investments: ids(m.investments),
    selected: m.selected,
    investmentAccounts: ids(m.investmentAccounts),
    included: ids(m.included),
    lastDate: m.lastDate,
    activePeriod: m.activePeriod,
    start: m.start,
    chart: m.chart,
    investmentHistory: m.investmentHistory,
    assets: m.assets,
    liabilities: m.liabilities,
    net: m.net,
    beginning: m.beginning,
    netChange: m.netChange,
    netPercent: m.netPercent,
    span: m.span,
    portfolio: m.portfolio,
    portfolioEnd: m.portfolioEnd,
    portfolioStart: m.portfolioStart,
    unknown: m.unknown,
    holdings: m.holdings.map(position),
    positions: m.positions.map(position),
    securityDetail: m.securityDetail && {
      name: m.securityDetail.name,
      price: m.securityDetail.price,
      change: m.securityDetail.change,
      value: m.securityDetail.value,
      points: m.securityDetail.points,
    },
    allocations: m.allocations,
    negativeAllocation: m.negativeAllocation,
    positiveAllocation: m.positiveAllocation,
    allocationTotal: m.allocationTotal,
    benchmarkOptions: m.benchmarkOptions.map((o) => o.symbol),
    performance: m.performance,
    returns: m.returns,
    returnReason: m.returnReason,
    lastInvestmentDate: m.lastInvestmentDate,
  };
}

async function run(world: (typeof worlds)[number], choices: Choices) {
  vi.stubGlobal(
    'fetch',
    vi.fn(async (url: string) => {
      const answer = (body: unknown, ok = true) => ({
        ok,
        status: ok ? 200 : 500,
        json: async () => structuredClone(body),
      });
      if (url === '/api/auth/status') return answer({ configured: true, authenticated: true });
      if (url === '/api/investments/cash-flows')
        return world.cashFlows ? answer(world.cashFlows) : answer({ error: 'no' }, false);
      return answer(url === '/api/overview' ? world.overview : {});
    }),
  );
  localStorage.clear();
  window.history.replaceState(null, '', pages[choices.page as string]);
  const hook = renderHook(() => useAppModel());
  await waitFor(() => expect(hook.result.current.loading).toBe(false));
  await act(async () => {
    const m = hook.result.current;
    navigate(pages[choices.page as string]);
    if (choices.dataset) m.setDataset(choices.dataset as string);
    if (choices.period) m.setPeriod(choices.period as string);
    if (choices.homePeriod) m.setHomePeriod(choices.homePeriod as string);
    if (choices.customRange) m.setCustomRange(choices.customRange as any);
    if (choices.investmentPeriod) m.setInvestmentPeriod(choices.investmentPeriod as string);
    if (choices.search) m.setSearch(choices.search as string);
    if (choices.selected) m.setSelected(choices.selected as string[]);
    if (choices.openSecurity) m.setOpenSecurity(choices.openSecurity as string);
    if (choices.allocation) m.setAllocation(choices.allocation as string);
  });
  if (choices.holdingSort) {
    const want = choices.holdingSort as { key: string; dir: string };
    await act(async () => hook.result.current.sortBy(want.key));
    if (hook.result.current.holdingSort.dir !== want.dir)
      await act(async () => hook.result.current.sortBy(want.key));
  }
  const out = derived(hook.result.current);
  hook.unmount();
  return out;
}

// The Docker image leaves src/app/ out, so there is nothing to compare there.
describe.skipIf(!existsSync(resolve(process.cwd(), 'src/app')))('iOS golden values', () => {
  it('match what useAppModel derives', async () => {
    const out = [];
    for (const world of worlds) {
      const cases = [];
      for (const choices of world.scenarios)
        cases.push({ in: choices, out: await run(world, choices) });
      out.push({ name: world.name, overview: world.overview, cashFlows: world.cashFlows, cases });
    }
    const text = JSON.stringify(out) + '\n';
    const path = resolve(folder, 'derived.json');
    if (process.env.UPDATE_IOS_GOLDEN) writeFileSync(path, text);
    expect(
      readFileSync(path, 'utf8') === text,
      'derived.json is out of date: UPDATE_IOS_GOLDEN=1 npx vitest run tests/ui/ios-derived.test.tsx',
    ).toBe(true);
  }, 60_000);
});
