import test from 'node:test';
import assert from 'node:assert/strict';
import { exchangeDate, parseYahooCloses, yahooSymbol } from '../server/lib/prices.ts';

test('Yahoo symbols: plain tickers only, upper-cased, a class dot becomes a dash', () => {
  assert.equal(yahooSymbol('voo'), 'VOO');
  assert.equal(yahooSymbol(' BRK.B '), 'BRK-B');
  assert.equal(yahooSymbol('FDRXX'), 'FDRXX');
  for (const bad of [
    '',
    '   ',
    null,
    undefined,
    'CUR:USD',
    'NOT A TICKER',
    'TOOLONGSYMBOLX',
    '$VOO',
    '../x',
  ])
    assert.equal(yahooSymbol(bad as any), null, String(bad));
});

const chart = (over: any = {}) => ({
  chart: {
    result: [
      {
        meta: { gmtoffset: -14400 },
        // 2026-10-01 and 2026-10-02 at 13:30 UTC (09:30 New York), then a day with no close
        timestamp: [1790861400, 1790947800, 1791034200],
        indicators: {
          quote: [{ close: [100.5, 101.25, null] }],
          adjclose: [{ adjclose: [90, 91, 92] }],
        },
        ...over,
      },
    ],
  },
});

test('closes are the plain close on the exchange day, not the adjusted one; days without a close are skipped', () => {
  assert.deepEqual(parseYahooCloses(chart(), 'X'), [
    { date: '2026-10-01', close: 100.5 },
    { date: '2026-10-02', close: 101.25 },
  ]);
});

test('closes that are not positive numbers are skipped, and rows come out in date order', () => {
  const body = chart({
    timestamp: [1790947800, 1790861400, 1791034200],
    indicators: { quote: [{ close: [101, 0, -3] }] },
  });
  assert.deepEqual(parseYahooCloses(body, 'X'), [{ date: '2026-10-02', close: 101 }]);
});

test('an error or an unexpected shape is refused, naming the symbol', () => {
  assert.throws(() => parseYahooCloses({ chart: { result: null } }, 'ZZZ'), /ZZZ/);
  assert.throws(() => parseYahooCloses({}, 'ZZZ'), /No chart data/);
  assert.throws(
    () => parseYahooCloses(chart({ indicators: { quote: [{}] } }), 'ZZZ'),
    /Unexpected chart format/,
  );
});

// One trading day in New York in winter (UTC-5), with made-up prices: Thursday 2026-12-17 opens at 14:30 UTC and
// closes at 21:00 UTC; the UTC date moves on at 19:00 New York time.
const NY = -18000;
const at = (iso: string) => Date.parse(iso) / 1000;
const OPEN_WED = at('2026-12-16T14:30:00Z'),
  OPEN_THU = at('2026-12-17T14:30:00Z'),
  CLOSE_WED = at('2026-12-16T21:00:00Z'),
  CLOSE_THU = at('2026-12-17T21:00:00Z');
const day = (timestamp: number[], close: (number | null)[], meta: object) => ({
  chart: {
    result: [
      {
        meta: { gmtoffset: NY, exchangeTimezoneName: 'America/New_York', ...meta },
        timestamp,
        indicators: { quote: [{ close }], adjclose: [{ adjclose: close }] },
      },
    ],
  },
});

test('the exchange day of a time is its New York date, even after midnight UTC', () => {
  assert.equal(exchangeDate(CLOSE_THU, NY), '2026-12-17');
  assert.equal(exchangeDate(at('2026-12-18T04:59:59Z'), NY), '2026-12-17');
  assert.equal(exchangeDate(at('2026-12-18T05:00:00Z'), NY), '2026-12-18');
});

test('before the open: yesterday is the official close, and an empty pre-market bar adds no day', () => {
  // 2026-12-17 07:00 New York (12:00 UTC): Wednesday's bar still holds a late print, Thursday's has no close yet.
  const body = day([OPEN_WED, OPEN_THU], [50.1, null], {
    regularMarketPrice: 50.25,
    regularMarketTime: CLOSE_WED,
  });
  assert.deepEqual(parseYahooCloses(body, 'X'), [{ date: '2026-12-16', close: 50.25 }]);
});

test('during the session: today is the live regular-market price, also over a separate live bar', () => {
  // 12:00 New York (17:00 UTC): the day's bar lags, and Yahoo sends the live bar again with its own time.
  const now = at('2026-12-17T17:00:00Z');
  const body = day([OPEN_WED, OPEN_THU, now - 60], [50.25, 51, 51.2], {
    regularMarketPrice: 51.4,
    regularMarketTime: now,
  });
  assert.deepEqual(parseYahooCloses(body, 'X'), [
    { date: '2026-12-16', close: 50.25 },
    { date: '2026-12-17', close: 51.4 },
  ]);
});

test('just after the close: today is the official close, not the last print in the daily bar', () => {
  // 16:05 New York (21:05 UTC): the bar still has the 15:59 price.
  const body = day([OPEN_WED, OPEN_THU], [50.25, 51.9], {
    regularMarketPrice: 52,
    regularMarketTime: CLOSE_THU,
  });
  assert.deepEqual(parseYahooCloses(body, 'X').at(-1), { date: '2026-12-17', close: 52 });
});

test('after midnight UTC, still Thursday in New York: a missing bar for the day is filled from the close', () => {
  // 21:22 New York, 2026-12-18 02:22 UTC: Yahoo's daily series has no Thursday bar yet.
  const body = day([OPEN_WED], [50.25], { regularMarketPrice: 52, regularMarketTime: CLOSE_THU });
  assert.deepEqual(parseYahooCloses(body, 'X'), [
    { date: '2026-12-16', close: 50.25 },
    { date: '2026-12-17', close: 52 },
  ]);
});

test('the regular-market price never rewrites an older day, and is ignored when missing or not positive', () => {
  const stale = day([OPEN_WED, OPEN_THU], [50.25, 52], {
    regularMarketPrice: 49,
    regularMarketTime: CLOSE_WED,
  });
  assert.deepEqual(parseYahooCloses(stale, 'X'), [
    { date: '2026-12-16', close: 50.25 },
    { date: '2026-12-17', close: 52 },
  ]);
  for (const meta of [
    {},
    { regularMarketPrice: 0, regularMarketTime: CLOSE_THU },
    { regularMarketPrice: 52 },
    { regularMarketPrice: '52', regularMarketTime: CLOSE_THU },
  ])
    assert.deepEqual(parseYahooCloses(day([OPEN_WED], [50.25], meta), 'X'), [
      { date: '2026-12-16', close: 50.25 },
    ]);
});
