// Writes the iOS app's "golden values": what the web's own calculations answer for made-up inputs. The Swift ports in
// src/app/MoneyrillKit/Sources/MoneyrillKit/Calc are tested against this file, so the app cannot drift from the web
// unnoticed. After changing a calculation:  npx tsx tests/ios-golden.ts   (--check only compares).
import { readFileSync, writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import * as accounts from '../src/web/lib/accounts.ts';
import * as calendar from '../src/web/lib/calendar.ts';
import * as format from '../src/web/lib/format.ts';
import { balanceHistory } from '../src/web/lib/history.ts';
import * as layout from '../src/web/lib/homeLayout.ts';
import * as periods from '../src/web/lib/periods.ts';
import * as dates from '../src/web/lib/reportDates.ts';
import * as summary from '../src/web/lib/summary.ts';
import { part2 } from './ios-golden-part2.ts';

export const GOLDEN_PATH = fileURLToPath(
  new URL('../src/app/MoneyrillKit/Tests/MoneyrillKitTests/TestData/golden.json', import.meta.url),
);

type Case = { in: unknown[]; out: unknown };
const cases: Record<string, Case[]> = {};

/** Record what `fn` answers for each list of arguments. */
function record(name: string, fn: (...args: any[]) => unknown, inputs: unknown[][]) {
  cases[name] = [
    ...(cases[name] ?? []),
    ...inputs.map((args) => ({ in: args, out: fn(...args) ?? null })),
  ];
}

// --- calendar ---
const days = [
  '2026-01-01',
  '2026-01-31',
  '2026-02-15',
  '2026-02-28',
  '2026-03-31',
  '2026-10-03',
  '2026-12-31',
  '2024-02-29',
  '2000-03-01',
];
const offsets = [-400, -31, -7, -1, 0, 1, 28, 365];
record('toIso', calendar.toIso, [
  [2026, 1, 5],
  [2026, 12, 31],
]);
record(
  'parseIso',
  calendar.parseIso,
  [...days, '2026-02-29', '2026-13-01', '2026-1-05', 'x', ''].map((d) => [d]),
);
record(
  'addDays',
  calendar.addDays,
  days.flatMap((d) => offsets.map((n) => [d, n])),
);
record('monthTitle', calendar.monthTitle, [
  [2026, 1],
  [2026, 9],
  [2024, 12],
]);
record(
  'dayLabel',
  calendar.dayLabel,
  days.map((d) => [d]),
);
record('monthGrid', calendar.monthGrid, [
  [2026, 2],
  [2026, 3],
  [2026, 8],
  [2024, 2],
  [2026, 12],
]);
record('shiftMonth', calendar.shiftMonth, [
  [2026, 1, -1],
  [2026, 12, 1],
  [2026, 3, -15],
  [2026, 6, 24],
]);
record(
  'addMonths',
  calendar.addMonths,
  days.flatMap((d) => [-12, -3, -1, 0, 1, 13].map((n) => [d, n])),
);

// --- format ---
// Halves matter: the web rounds them away from zero, and Swift's defaults do not.
const amounts = [
  null,
  0,
  0.005,
  -0.005,
  0.125,
  0.5,
  -0.5,
  1,
  1.005,
  2.675,
  12.5,
  -5,
  99.995,
  999,
  999.95,
  1000,
  1049,
  1050,
  1234.5,
  -1234.567,
  12840,
  80939.5,
  999999,
  1_250_000,
  -2_345_678.9,
  999_950_000,
  4.2e12,
];
const withPrivacy = (fn: (v: any, compact?: boolean) => string) => {
  return (v: any, compact: boolean, hidden: boolean) => {
    format.setPrivateMode(hidden);
    try {
      return fn(v, compact);
    } finally {
      format.setPrivateMode(false);
    }
  };
};
const moneyInputs = amounts.flatMap((v) =>
  [false, true].flatMap((compact) => [false, true].map((hidden) => [v, compact, hidden])),
);
record('price', withPrivacy(format.price), moneyInputs);
record('cash', withPrivacy(format.cash), moneyInputs);
record(
  'cashWhole',
  withPrivacy((v) => format.cashWhole(v)),
  moneyInputs.filter((i) => !i[1]),
);
record(
  'shares',
  withPrivacy((v) => format.shares(v)),
  [null, 0, 1, 10.5, 0.000005, 0.123456789, 1234567.000015, -3.5].flatMap((v) =>
    [false, true].map((hidden) => [v, false, hidden]),
  ),
);
record(
  'number',
  format.number,
  [null, '2.5', '12840.00000000', '-0.10000000'].map((v) => [v]),
);
record(
  'percent',
  format.percent,
  [null, 0, -0, 9.056, -0.4, 0.125, -0.125, 0.375, 2.675, 1.005, -0.001, 100, 12345.678].map(
    (v) => [v],
  ),
);
record('share', format.share, [
  [1, 3],
  [35.9, 100],
  [0, 10],
  [5, 0],
  [5, -1],
  [1, 800],
  [-1, 4],
]);
record('delta', format.delta, [
  [5, null],
  [5, 2],
  [-3, 4],
]);
record('pct', format.pct, [
  [110, 100],
  [5, 0],
  [5, -3],
  [5, null],
  [90.5, 120],
]);
record(
  'dateLabel',
  format.dateLabel,
  days.map((d) => [d]),
);
record(
  'dateLabelYear',
  format.dateLabelYear,
  days.map((d) => [d]),
);

// --- periods ---
record(
  'startDate',
  periods.startDate,
  [...days, '2026-04-15', '2026-07-15'].flatMap((d) =>
    ['1W', ...periods.PERIODS, 'CUSTOM', 'nonsense'].map((p) => [d, p]),
  ),
);
const snapshots = ['2026-10-03', '2026-09-20', '2026-09-28', '2026-10-05'];
record(
  'openingDate',
  periods.openingDate,
  ['2026-09-01', '2026-09-26', '2026-09-27', '2026-10-03', '2026-10-09'].flatMap((start) =>
    ['1W', 'CUSTOM', '1M'].map((p) => [start, p, snapshots]),
  ),
);

// --- accounts and history ---
const account = (id: string, extra: object) => ({
  id,
  connection_id: null,
  name: `Account ${id}`,
  institution: 'Example Bank',
  kind: 'cash',
  currency: 'USD',
  mask: '1111',
  included: true,
  source: 'simulated',
  last_synced: null,
  last_error: null,
  provider_as_of: null,
  holdings_as_of: null,
  balance: '100.10000000',
  balance_adjustment: null,
  balance_date: '2026-10-01',
  provenance: 'simulated',
  ...extra,
});
const people = [
  account('a', {}),
  account('b', { kind: 'credit', balance: '250.20000000', source: 'manual' }),
  account('c', { kind: 'investment', balance: '5000.00000000', source: 'plaid_sandbox' }),
  account('d', { kind: 'loan', balance: null, source: 'plaid_production', name: 'Car loan' }),
  account('e', { kind: 'investment', source: 'manual', institution: 'Northwind', balance: '0.20' }),
  account('f', { kind: 'cash', source: 'imported', balance: '0.10' }),
];
record(
  'visibleAccounts',
  (a, production, dataset) =>
    accounts.visibleAccounts(a, production, dataset).map((x: any) => x.id),
  [false, true].flatMap((production) =>
    ['simulated', 'connected'].map((dataset) => [people, production, dataset]),
  ),
);
record(
  'balanceEditable',
  accounts.balanceEditable,
  people.map((a) => [a]),
);
const holding = (account_id: string, date: string, provenance: string) => ({
  account_id,
  security_id: 's',
  date,
  quantity: '1',
  price: '1',
  value: '1',
  cost_basis: null,
  symbol: 'ABC',
  name: 'Made-up fund',
  asset_class: 'Equities',
  provenance,
});
const heldSets = [
  [],
  [holding('c', '2026-09-01', 'plaid')],
  [holding('c', '2026-09-01', 'manual')],
];
record('holdingsEditable', accounts.holdingsEditable, [
  ...heldSets.flatMap((h) => people.map((a) => [a, h])),
  [{ ...people[2], holdings_as_of: '2026-09-02' }, heldSets[1]],
  [{ ...people[2], holdings_as_of: '2026-09-01' }, heldSets[1]],
]);
record(
  'searchAccounts',
  (a, s) => accounts.searchAccounts(a, s).map((x: any) => x.id),
  ['', 'north', 'LOAN', 'example bank', 'zzz', 'a example'].map((s) => [people, s]),
);
const snapshot = (account_id: string, date: string, current_balance: string | null) => ({
  account_id,
  date,
  current_balance,
  provenance: 'simulated',
});
const history = [
  snapshot('a', '2026-10-03', '110.00'),
  snapshot('a', '2026-09-01', '0.10'),
  snapshot('b', '2026-09-02', '0.20'),
  snapshot('d', '2026-09-03', null),
  snapshot('d', '2026-09-04', '50.00'),
  snapshot('zz', '2026-09-05', '9.00'),
  snapshot('f', '2026-09-28', '0.30'),
];
record('lastBalanceDate', accounts.lastBalanceDate, [[history], [history.slice(1, 3)]]);
record('summarizeNetWorth', accounts.summarizeNetWorth, [[people], [[]], [people.slice(0, 2)]]);
record(
  'balanceHistory',
  balanceHistory,
  ['2026-01-01', '2026-09-03', '2027-01-01'].flatMap((from) =>
    [false, true].map((signed) => [people, history, from, signed]),
  ),
);

// --- summary ---
record(
  'spell',
  summary.spell,
  [0, 1, 10, 12, 13, 100, 2.5, -1].map((n) => [n]),
);
record(
  'greeting',
  summary.greeting,
  [0, 11, 12, 17, 18, 23].map((h) => [h]),
);
record('pageTitle', summary.pageTitle, [
  ['Home', 9],
  ['Accounts', 9],
  ['Settings', 20],
]);
record('homeSentence', summary.homeSentence, [[]]);
record(
  'accountsSentence',
  summary.accountsSentence,
  [0, 1, 3, 14].flatMap((count) =>
    [0, 1, 2].flatMap((problems) =>
      [null, 0.5, 1, 5.2, 24, 30, 80].map((syncedHoursAgo) => [
        { count, problems, syncedHoursAgo },
      ]),
    ),
  ),
);
const ranges = ['1W', '1M', '2M', '3M', '6M', 'YTD', '1Y', 'ALL', 'CUSTOM', 'nonsense'];
const spans = [
  null,
  { from: '2026-09-01', to: '2026-10-03', early: false },
  { from: '2026-09-20', to: '2026-10-03', early: true },
];
const periodInputs = ranges.flatMap((p) => spans.map((s) => [p, s]));
record('periodPhrase', (p, s) => summary.periodPhrase(p, s ?? undefined), periodInputs);
record('changePhrase', (p, s) => summary.changePhrase(p, s ?? undefined), periodInputs);
record(
  'periodName',
  summary.periodName,
  ranges.map((p) => [p]),
);
record(
  'allocationSentence',
  summary.allocationSentence,
  [null, { name: 'US stocks', share: 62.4 }, { name: 'Cash', share: 49.5 }].map((a) => [a]),
);
record(
  'bestPeriodSentence',
  summary.bestPeriodSentence,
  [
    null,
    { unit: 'month', name: 'September', kept: 3500.5 },
    { unit: 'year', name: 'x', kept: 0 },
  ].map((b) => [b]),
);
record(
  'investmentsSentence',
  summary.investmentsSentence,
  [null, 0, 4.125, -2.5].flatMap((change) =>
    ['return', 'value'].flatMap((kind) =>
      [true, false].map((hasAccounts) => [
        { hasAccounts, value: 81234.5, change, kind, period: 'YTD' },
      ]),
    ),
  ),
);
record(
  'transactionsSentence',
  summary.transactionsSentence,
  [0, 7, 100].flatMap((count) =>
    [0, 1, 3].map((pending) => [{ count, more: count === 100, out: 1200.5, inn: 3000, pending }]),
  ),
);
const specs: dates.DateSpec[] = [
  { mode: 'all' },
  ...dates.PRESETS.map((p) => ({ mode: 'preset' as const, id: p.id })),
  { mode: 'last', n: 1, unit: 'month' },
  { mode: 'last', n: 3, unit: 'week' },
  { mode: 'last', n: 90, unit: 'day' },
  { mode: 'last', n: 2, unit: 'quarter' },
  { mode: 'last', n: 1, unit: 'year' },
  { mode: 'range', from: '2026-01-05', to: '2026-03-09' },
];
record(
  'reportLead',
  summary.reportLead,
  specs.map((s) => [s]),
);
record(
  'reportsSentence',
  summary.reportsSentence,
  [true, false].flatMap((filtered) =>
    [
      [0, 0, null],
      [0, 50, null],
      [1000, 400, 60],
      [1000, 400, 59.5],
      [100, 150, -50],
      [100, 10, null],
    ].map(([income, spending, rate]) => [{ lead: 'This year', income, spending, rate, filtered }]),
  ),
);
record(
  'monthSentence',
  summary.monthSentence,
  [
    [0, 0, null],
    [0, 20, null],
    [100, 20, null],
    [100, 150, -50],
    [100, 68, 32],
  ].map(([income, expenses, rate]) => [{ income, expenses, rate }]),
);
record(
  'assetsSentence',
  summary.assetsSentence,
  [0, 2500.5].map((liabilities) => [{ assets: 90000, liabilities }]),
);
record(
  'portfolioSentence',
  (p: any) => summary.portfolioSentence({ ...p, span: p.span ?? undefined }),
  [null, 1.234, -0.5].flatMap((change) =>
    spans.map((span) => [{ change, period: 'CUSTOM', span }]),
  ),
);
record(
  'clock',
  summary.clock,
  ['00:00', '06:05', '12:00', '13:00', '23:59', 'soon'].map((t) => [t]),
);
record('scheduleSentence', summary.scheduleSentence, [
  ...[null, 'hours', 'days', 'weekly', 'monthly'].flatMap((frequency) =>
    [1, 3].map((every) => [
      { enabled: true, frequency, every, weekday: 1, day: 22, time: '06:30' },
    ]),
  ),
  ...[1, 2, 3, 4, 11, 12, 13, 21].map((day) => [
    { enabled: true, frequency: 'monthly', every: 1, weekday: 0, day, time: '13:00' },
  ]),
  [{ enabled: false, frequency: 'days', every: 1, weekday: 0, day: 1, time: '06:00' }],
  [{ enabled: true, frequency: 'hours', every: 1, weekday: 0, day: 1, time: '00:00' }],
]);
record(
  'settingsSentence',
  summary.settingsSentence,
  [0, 1, 2, 15].map((attention) => [{ attention }]),
);

// --- home layout ---
const base = layout.DEFAULT_LAYOUT;
record(
  'parseLayout',
  layout.parseLayout,
  [
    null,
    '',
    'nonsense',
    '{}',
    '{"v":1,"order":["assets"]}',
    '{"v":2,"order":["accounts","month","month","bogus"],"hidden":["month","month","x"],"compare":"year"}',
    '{"v":2,"order":[],"hidden":"no","compare":"never"}',
    JSON.stringify(base),
  ].map((raw) => [raw]),
);
record('visibleWidgets', layout.visibleWidgets, [[base]]);
record('toggleWidget', layout.toggleWidget, [
  [base, 'month'],
  [base, 'spending'],
]);
record('moveWidget', layout.moveWidget, [
  [base, 'accounts', 'month'],
  [base, 'month', 'accounts'],
  [base, 'month', 'month'],
  [base, 'bogus', 'month'],
]);
record('dropIndex', layout.dropIndex, [
  [[10, 20, 30], 5],
  [[10, 20, 30], 25],
  [[10, 20, 30], 99],
]);
record('moveWidgetTo', layout.moveWidgetTo, [
  [base, 'accounts', 0],
  [base, 'month', 99],
  [base, 'month', -4],
  [base, 'month', 0],
  [base, 'bogus', 1],
]);
record('nudgeWidget', layout.nudgeWidget, [
  [base, 'month', -1],
  [base, 'month', 1],
  [base, 'accounts', 1],
]);

// --- report dates ---
const todays = ['2026-01-01', '2026-03-31', '2026-10-03', '2024-02-29'];
record(
  'lastRange',
  dates.lastRange,
  todays.flatMap((t) => dates.UNITS.flatMap((u) => [1, 2, 13].map((n) => [n, u, t]))),
);
record(
  'resolveSpec',
  dates.resolveSpec,
  todays.flatMap((t) => specs.map((s) => [s, t])),
);
record(
  'specLabel',
  dates.specLabel,
  specs.map((s) => [s]),
);
record('rangeLabel', dates.rangeLabel, [
  [null, null],
  ['2026-01-05', null],
  [null, '2026-03-09'],
  ['2026-05-01', '2026-09-30'],
]);
record(
  'shortDay',
  dates.shortDay,
  days.map((d) => [d]),
);
record(
  'parseSpec',
  dates.parseSpec,
  [
    ...specs,
    null,
    5,
    { mode: 'preset', id: 'never' },
    { mode: 'last', n: 0, unit: 'day' },
    { mode: 'last', n: 1.5, unit: 'day' },
    { mode: 'last', n: 101, unit: 'year' },
    { mode: 'range', from: '2026-03-01', to: '2026-02-01' },
    { mode: 'range', from: '2026-02-30', to: '2026-03-01' },
  ].map((v) => [v]),
);

part2(record, people);

/** The colours of both themes, from the stylesheet itself. */
function theme() {
  const css = readFileSync(new URL('../src/web/theme.css', import.meta.url), 'utf8');
  const block = (selector: string) => {
    const start = css.indexOf(`\n${selector} {`);
    const body = css.slice(start, css.indexOf('\n}', start));
    return Object.fromEntries(
      [...body.matchAll(/--([\w-]+):\s*([^;]+);/g)].map((m) => [m[1], m[2].trim()]),
    );
  };
  return { dark: block(':root'), light: block(":root[data-theme='light']") };
}

export const golden = () => JSON.stringify({ theme: theme(), cases }, null, 1) + '\n';

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  if (process.argv.includes('--check')) {
    if (readFileSync(GOLDEN_PATH, 'utf8') !== golden()) {
      console.error('golden.json is out of date: run  npx tsx tests/ios-golden.ts');
      process.exit(1);
    }
  } else {
    writeFileSync(GOLDEN_PATH, golden());
    console.log(`wrote ${Object.values(cases).flat().length} cases`);
  }
}
