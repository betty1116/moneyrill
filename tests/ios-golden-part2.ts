// Golden values for the second set of calculations; see ios-golden.ts.
import * as holdings from '../src/web/lib/holdings.ts';
import * as performance from '../src/web/lib/performance.ts';
import * as reports from '../src/web/lib/reports.ts';
import * as rules from '../src/web/lib/rules.ts';
import * as compare from '../src/web/lib/spendingCompare.ts';
import * as splits from '../src/web/lib/splits.ts';
import * as transactions from '../src/web/lib/transactions.ts';
import { addDays } from '../src/web/lib/calendar.ts';

type Record = (name: string, fn: (...args: any[]) => unknown, inputs: unknown[][]) => void;

// The web spreads `provenance` into its holding rows; no page shows it and the app does not keep it.
const bare = (v: unknown) =>
  v == null ? v : JSON.parse(JSON.stringify(v, (k, x) => (k === 'provenance' ? undefined : x)));
const rowsOnly =
  (fn: (...args: any[]) => unknown) =>
  (...args: any[]) =>
    bare(fn(...args));

export function part2(record: Record, people: any[]) {
  // --- holdings ---
  const price = (symbol: string, date: string, close: string) => ({ symbol, date, close });
  const prices = [
    price('AAA', '2026-09-30', '110'),
    price('AAA', '2026-09-01', '100'),
    price('AAA', '2026-09-15', '105'),
    price('BBB', '2026-10-01', '500'), // more than double the bank's price: not used
    price('CCC', '2026-08-01', '10'), // too old: not used
  ];
  const holding = (
    account_id: string,
    security_id: string,
    date: string,
    symbol: string | null,
    quantity: string | null,
    unit: string | null,
    value: string | null,
    cost_basis: string | null = null,
    asset_class = 'Equities',
  ) => ({
    account_id,
    security_id,
    date,
    quantity,
    price: unit,
    value,
    cost_basis,
    symbol,
    name: `${symbol ?? 'Unlisted'} made-up fund`,
    asset_class,
    provenance: 'plaid',
  });
  const held: any[] = [
    holding('c', '1', '2026-09-02', 'AAA', '10', '101', '1010', '900'),
    holding('c', '1', '2026-10-01', 'AAA', '10', '108', '1080', '900'),
    holding('c', '2', '2026-09-02', 'BBB', '2', '190', '380'),
    holding('c', '2', '2026-10-01', 'BBB', '2', '200', '400'),
    holding('c', '3', '2026-10-01', null, null, null, '75.50', null, 'Cash'),
    holding('e', '1', '2026-10-02', 'aaa ', '5', '109', '545', null),
    holding('e', '4', '2026-10-02', 'CCC', '1', '9', '9', '10', 'Bonds'),
  ];
  const owners = [
    { ...people[2], balance: '2000.00', balance_adjustment: '10.00' },
    { ...people[4], balance: '554.02' },
  ];
  const starts = ['2026-09-01', '2026-09-20', '2026-10-01', '2027-01-01'];
  record('priceHistory', (p) => Object.fromEntries(holdings.priceHistory(p)), [[prices], [[]]]);
  const rowInputs = starts.flatMap((s) => [
    [owners, held, s, prices],
    [owners, held, s, []],
    [[{ ...owners[0], source: 'simulated', holdings_as_of: '2026-09-02' }], held, s, prices],
  ]);
  record('buildHoldingRows', rowsOnly(holdings.buildHoldingRows), rowInputs);
  const rows = holdings.buildHoldingRows(owners, held, '2026-09-01', prices);
  record('aggregatePositions', rowsOnly(holdings.aggregatePositions), [[rows], [[]]]);
  const positions = holdings.aggregatePositions(rows);
  record(
    'sortPositions',
    rowsOnly(holdings.sortPositions),
    ['symbol', 'name', 'gain', 'quantity', 'price', 'value', 'change'].flatMap((key) =>
      ['asc', 'desc'].map((dir) => [positions, { key, dir }]),
    ),
  );
  record('nextSort', holdings.nextSort, [
    [{ key: 'value', dir: 'desc' }, 'value'],
    [{ key: 'value', dir: 'desc' }, 'symbol'],
    [{ key: 'symbol', dir: 'asc' }, 'value'],
  ]);
  record(
    'buildSecurityDetail',
    rowsOnly((open, r, h, ids, start, p) =>
      holdings.buildSecurityDetail(open, r, h, new Set(ids), start, p),
    ),
    ['AAA', 'aaa ', 'BBB', 'Unlisted made-up fund', 'none', null].flatMap((s) =>
      ['2026-09-01', '2026-10-01'].flatMap((start) => [
        [s, rows, held, ['c', 'e'], start, prices],
        [s, rows, held, ['c'], start, []],
      ]),
    ),
  );
  record(
    'allocate',
    holdings.allocate,
    ['security', 'asset', 'account'].map((g) => [rows, g]),
  );

  // --- performance ---
  const balances = Array.from({ length: 30 }, (_, i) => ({
    account_id: i % 7 === 0 ? 'e' : 'c',
    date: addDays('2026-01-20', i * 9),
    current_balance: i === 11 ? null : String(10000 + i * 137 - (i % 5) * 210),
    provenance: 'plaid',
  }));
  const history = balances.map((b, i) => ({
    date: b.date,
    value: b.current_balance === null ? null : 10000 + i * 137 - (i % 5) * 210,
  }));
  const flows = [
    { date: '2026-02-01', amount: 500 },
    { date: '2026-03-15', amount: -250.5 },
    { date: '2026-06-30', amount: 1000 },
    { date: '2026-09-02', amount: 20000 },
  ];
  const benchmarks = Array.from({ length: 80 }, (_, i) => ({
    symbol: i % 2 ? 'US bonds' : 'SPY',
    date: addDays('2026-01-10', Math.floor(i / 2) * 7),
    level: String(100 + ((i * 3) % 17) + i / 10),
    provenance: 'test',
  }));
  record(
    'availableBenchmarks',
    performance.availableBenchmarks,
    [true, false].flatMap((s) => [
      [benchmarks, s],
      [[], s],
    ]),
  );
  record(
    'benchmarkSeries',
    performance.benchmarkSeries,
    ['2026-01-01', '2026-03-03', '2030-01-01'].flatMap((from) =>
      ['SPY', 'US bonds', 'QQQ'].map((s) => [benchmarks, s, from]),
    ),
  );
  record('performanceSeries', performance.performanceSeries, [
    [history, benchmarks.filter((b) => b.symbol === 'SPY'), 10000],
    [history, [], null],
  ]);
  record('periodReturn', performance.periodReturn, [
    ['2026-01-31', '2026-02-28', 10000, 11000, flows],
    ['2026-02-28', '2026-03-31', 0, 100, []],
    ['2026-03-01', '2026-03-31', 100, 0, [{ date: '2026-03-02', amount: -500 }]],
  ]);
  const returnInputs = [
    '1900-01-01',
    '2026-01-01',
    '2026-02-01',
    '2026-05-17',
    '2026-07-01',
    '2026-10-01',
    '2027-06-01',
  ].flatMap((range) =>
    [null, '2026-03-10', '2027-01-01'].map((from) => [history, flows, range, from]),
  );
  record('portfolioReturn', performance.portfolioReturn, returnInputs);
  const result = performance.portfolioReturn(history, flows, '2026-02-01')!;
  record(
    'returnStatus',
    performance.returnStatus,
    [true, false].flatMap((wholePortfolio) =>
      [true, false].flatMap((flowsLoaded) =>
        [null, '2030-01-01'].flatMap((flowsFrom) =>
          [null, result].map((r) => [
            {
              wholePortfolio,
              flowsLoaded,
              flowsFrom,
              lastBalanceDate: '2026-10-01',
              result: r,
            },
          ]),
        ),
      ),
    ),
  );
  record('appearanceFlows', performance.appearanceFlows, [
    [[{ id: 'c' }, { id: 'e' }], balances],
    [[{ id: 'c' }], balances],
    [[], balances],
  ]);
  record('valueSeries', performance.valueSeries, [[result]]);
  record('returnChart', performance.returnChart, [
    [result.points, benchmarks.filter((b) => b.symbol === 'SPY')],
  ]);
  record('withBenchmarks', performance.withBenchmarks, [
    [performance.returnChart(result.points, []), benchmarks, ['SPY', 'US bonds'], result.from],
  ]);

  // --- reports ---
  const slice = (id: number, amount: string, share: number) => ({
    category: { id, name: `Category ${id}`, emoji: '🍞', group: 'Made up' },
    amount,
    share,
  });
  const many = Array.from({ length: 16 }, (_, i) =>
    slice(i + 1, `${900 - i * 10}.10`, 6.3 - i / 10),
  );
  record(
    'legend',
    reports.legend,
    [
      [],
      many.slice(0, 3),
      many.slice(0, 12),
      many,
      [...many.slice(0, 2), slice(99, '-5.00', -1)],
    ].map((s) => [s]),
  );
  const series = ['2025-10-01', '2025-11-01', '2026-01-01', '2026-04-01'].map((start, i) => ({
    start,
    end: addDays(start, 29),
    income: `${1000 + i}.50`,
    expenses: `${400 + i}.25`,
    net: `${600}.25`,
    partial: i === 3,
  }));
  const intervals = ['month', 'quarter', 'year'];
  record(
    'periodLabel',
    reports.periodLabel,
    intervals.flatMap((n) => series.flatMap((p) => [true, false].map((long) => [p, n, long]))),
  );
  record(
    'periodTitle',
    reports.periodTitle,
    intervals.flatMap((n) => series.map((p) => [p, n])),
  );
  record(
    'periodOf',
    reports.periodOf,
    intervals.flatMap((n) =>
      ['2026-01-01', '2026-02-14', '2026-12-31', '2024-02-29'].map((d) => [d, n]),
    ),
  );
  record(
    'chartRows',
    reports.chartRows,
    intervals.map((n) => [series, n]),
  );
  record(
    'historyRows',
    reports.historyRows,
    ['income', 'expense'].map((t) => [series, t, 'month']),
  );
  record('toCsv', reports.toCsv, [
    [
      ['Name', 'Amount'],
      [
        ['plain', '12.50'],
        ['=SUM(A1)', '-5'],
        ['+1', '-abc'],
        ['@x', null],
        ['with, comma', 'say "hi"'],
        ['two\nlines', '\ttab'],
      ],
    ],
    [['Only'], []],
  ]);
  record(
    'averageOf',
    reports.averageOf,
    [
      [],
      [{ value: '10.00', partial: true }],
      [
        { value: '10.00', partial: false },
        { value: '0', partial: false },
        { value: '0.01', partial: false },
        { value: '999', partial: true },
      ],
    ].map((r) => [r]),
  );

  // --- spending comparison ---
  const modes = compare.COMPARE_MODES.map(([m]) => m);
  const todays = ['2026-01-15', '2026-03-31', '2026-10-03', '2024-02-29'];
  record(
    'comparisonPlan',
    compare.comparisonPlan,
    modes.flatMap((m) => todays.map((t) => [m, t])),
  );
  record(
    'weekStart',
    compare.weekStart,
    todays.map((t) => [t]),
  );
  const spend = (mode: string, today: string) =>
    Array.from({ length: 90 }, (_, i) => ({
      start:
        mode === 'year'
          ? `${2025 + Math.floor((i % 24) / 12)}-${String((i % 12) + 1).padStart(2, '0')}-01`
          : addDays(today, -i * 3),
      expenses: `${(i * 7) % 90}.${(i % 10) + 10}`,
    }));
  record(
    'buildComparison',
    (m, t, s) => {
      const c = compare.buildComparison(m, t, s);
      return { ...c, current: c.current.toNumber(), previousSoFar: c.previousSoFar.toNumber() };
    },
    modes.flatMap((m) =>
      todays.flatMap((t) => [
        [m, t, spend(m, t)],
        [m, t, []],
      ]),
    ),
  );

  // --- splits ---
  record(
    'parseCents',
    splits.parseCents,
    ['12.5', '0', '12.345', '-1', ' 7.10 ', '', 'abc', '1,000', '0.29', '1234567.89'].map((t) => [
      t,
    ]),
  );
  record(
    'formatCents',
    splits.formatCents,
    [0, 5, 1250, -5, 123456789].map((c) => [c]),
  );
  record(
    'totalCents',
    splits.totalCents,
    ['12.50', '-12.50000000', '0.29', '1.005', '0'].map((a) => [a]),
  );
  const part = (amount: string) => ({ amount, category_id: null, notes: '', date: null });
  const drafts = [
    [part('10')],
    [part('5'), part('4.99')],
    [part('5'), part('5.01')],
    [part('10'), part('0')],
    [part('6'), part('4')],
  ];
  record(
    'remainingCents',
    splits.remainingCents,
    drafts.map((d) => [1000, d]),
  );
  record(
    'draftProblem',
    splits.draftProblem,
    drafts.map((d) => [1000, d]),
  );
  record('splitBody', splits.splitBody, [
    ['-10.00', drafts[4]],
    ['10.00', [part('6'), { ...part('4'), category_id: 3, notes: 'n', date: '2026-02-01' }]],
  ]);
  record('evenShares', splits.evenShares, [
    [1000, 3],
    [1, 2],
    [100, 7],
    [0, 2],
  ]);
  record(
    'spreadDates',
    splits.spreadDates,
    ['same', 'weekly', 'monthly'].map((s) => ['2026-01-31', 4, s]),
  );

  // --- transactions ---
  const row = (id: string, date: string, amount: string, extra: object = {}) => ({
    id,
    account_id: 'a',
    account_name: 'Checking',
    account_mask: '1111',
    institution: 'Example Bank',
    account_included: true,
    account_kind: 'cash',
    date,
    provider_date: date,
    user_date: null,
    amount,
    currency: 'USD',
    name: `Row ${id}`,
    merchant_name: id === 'b' ? 'Corner Shop' : null,
    pending: false,
    notes: '',
    category: null,
    category_source: 'none',
    rule_id: null,
    source: 'plaid',
    splits: [],
    split_balanced: true,
    activity: 'bank',
    investment: null,
    ...extra,
  });
  const investment = (
    type: string,
    subtype: string | null,
    quantity: string,
    unit: string | null,
    symbol: string | null,
  ) => ({
    type,
    subtype,
    quantity,
    price: unit,
    fees: null,
    security: symbol ? { symbol, name: symbol } : null,
  });
  const list = [
    row('a', '2026-10-01', '12.50'),
    row('b', '2026-10-03', '-100.00'),
    row('c', '2026-10-01', '0.10', { account_kind: 'investment' }),
    row('d', '2026-10-03', '50', {
      activity: 'investment',
      investment: investment('buy', 'buy', '10.00000000', '500', 'VOO'),
    }),
    row('e', '2026-09-01', '0.20'),
  ];
  record('sortTransactions', (l) => transactions.sortTransactions(l).map((t: any) => t.id), [
    [list],
  ]);
  record(
    'groupByDate',
    (l, skipInvestments) =>
      transactions
        .groupByDate(l, { skipInvestments })
        .map((g) => ({ date: g.date, rows: g.rows.map((t: any) => t.id), net: g.net })),
    [true, false].map((s) => [list, s]),
  );
  record(
    'merchantOf',
    transactions.merchantOf,
    list.map((t) => [t]),
  );
  record(
    'isInvestmentRow',
    transactions.isInvestmentRow,
    list.map((t) => [t]),
  );
  record(
    'activityLabel',
    transactions.activityLabel,
    list.map((t) => [t]),
  );
  record(
    'investmentLabel',
    transactions.investmentLabel,
    [
      ['buy', 'buy', '10', '500', 'VOO'],
      ['sell', 'sell', '-2.50000000', '10.005', null],
      ['buy', null, '0', '5', 'X'],
      ['buy', null, '3', '0', 'X'],
      ['cash', 'dividend', '0', null, null],
      ['cash', 'qualified_dividend', '0', null, 'X'],
      ['fee', 'management_fee', '0', null, null],
      ['fee', 'fee', '0', null, null],
      ['transfer', 'transfer', '5', null, null],
      ['transfer', null, '-5', null, null],
      ['transfer', 'deposit', '0', null, null],
      ['cancel', null, '0', null, null],
      ['other_thing', null, '0', null, null],
    ].map(([type, subtype, quantity, unit, symbol]) => [
      { type, subtype, quantity, price: unit, symbol },
    ]),
  );
  record(
    'longDate',
    transactions.longDate,
    ['2026-01-01', '2026-10-03'].map((d) => [d]),
  );

  // --- rules ---
  const draft = (extra: object) => ({ ...rules.emptyDraft(), ...extra });
  const full = draft({
    merchantValues: [' vmware ', '', 'amazon'],
    statementOn: true,
    statementOp: 'starts_with',
    statementValues: ['ACH'],
    amountOn: true,
    amountOp: 'between',
    amount: '$10',
    amount2: '20.5',
    categoriesOn: true,
    categories: [1, 2],
    accountsOn: true,
    accounts: ['a'],
    categoryId: 3,
  });
  record(
    'bodyOf',
    rules.bodyOf,
    [
      draft({}),
      draft({ merchantValues: ['x'] }),
      draft({ merchantOn: false }),
      draft({ merchantOn: false, categoryId: 1 }),
      draft({ merchantOn: false, statementOn: true }),
      draft({ merchantOn: false, amountOn: true, amount: 'ten' }),
      draft({ merchantOn: false, amountOn: true, amountOp: 'between', amount: '1' }),
      draft({ merchantOn: false, categoriesOn: true }),
      draft({ merchantOn: false, accountsOn: true }),
      full,
    ].map((d) => [d]),
  );
  const saved = (rules.bodyOf(full) as any).body;
  const rule = {
    id: 1,
    sort_order: 1,
    ...saved,
    category: { id: 3, name: 'x', emoji: null },
    last_applied_at: null,
    last_applied_count: null,
  };
  record('draftOf', rules.draftOf, [
    [rule],
    [{ ...rule, conditions: { amount: { direction: 'credit', op: 'gt', value: '5' } } }],
  ]);
  record(
    'describeConditions',
    (c) => rules.describeConditions(c, { category: (i) => `#${i}`, account: (i) => `@${i}` }),
    [[saved.conditions], [{ amount: { direction: 'debit', op: 'eq', value: '12' } }], [{}]],
  );
  record(
    'moved',
    rules.moved,
    [
      [0, 2],
      [2, 0],
      [1, 1],
      [-1, 0],
      [0, 3],
    ].map(([a, b]) => [[1, 2, 3], a, b]),
  );
  record(
    'matchSummary',
    rules.matchSummary,
    [
      [0, 0, 0, 0],
      [1, 0, 0, 0],
      [0, 0, 0, 1],
      [2, 3, 0, 0],
      [5, 40, 1, 2],
    ].map(([matching, edited, split, manual]) => [
      { matching, skipped: { edited, split, manual } },
    ]),
  );
  record('ruleAccounts', (a) => rules.ruleAccounts(a).map((x: any) => x.id), [[people]]);
}
