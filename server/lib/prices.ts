export type Close = { date: string; close: number };

/** The symbol Yahoo expects for a held ticker (BRK.B is BRK-B); null for anything that is not a plain ticker. */
export function yahooSymbol(symbol: string | null | undefined): string | null {
  const s = (symbol || '').trim().toUpperCase();
  return /^[A-Z0-9][A-Z0-9.-]{0,9}$/.test(s) ? s.replace('.', '-') : null;
}

/** The exchange's local calendar day of a Unix time, given its offset from UTC in seconds. */
export function exchangeDate(unixSeconds: number, gmtoffset: number) {
  return new Date((unixSeconds + gmtoffset) * 1000).toISOString().slice(0, 10);
}

/**
 * One value per exchange trading day from a Yahoo Finance chart response (`interval=1d`), oldest first.
 * `series` picks the values that line up with `timestamp` (the plain or the adjusted close). Days without a
 * positive value are skipped, and of two bars on one day (Yahoo sometimes sends the live bar separately) the
 * later wins.
 *
 * The latest day comes from `meta.regularMarketPrice`, on the day of `meta.regularMarketTime`: the regular
 * session's last price, which is the official close once the market has closed. Yahoo's daily bars lag it: for
 * hours after the close (past midnight UTC) the day's bar can still be missing or hold an earlier price. It never
 * replaces a day older than the newest bar (before the open it is the previous session's close). For that day the
 * adjusted close equals the plain close, because adjustments only ever revise earlier days.
 */
export function yahooDailySeries(
  body: any,
  symbol: string,
  series: (result: any) => unknown,
): { date: string; value: number }[] {
  const result = body?.chart?.result?.[0];
  if (!result) throw new Error(`No chart data for ${symbol}`);
  const timestamps: unknown = result.timestamp;
  const values: unknown = series(result);
  const offset = Number(result.meta?.gmtoffset ?? 0);
  if (!Array.isArray(timestamps) || !Array.isArray(values))
    throw new Error(`Unexpected chart format for ${symbol}`);
  const byDate = new Map<string, number>();
  timestamps.forEach((t, i) => {
    const value = values[i];
    if (typeof t !== 'number' || typeof value !== 'number' || !(value > 0)) return;
    byDate.set(exchangeDate(t, offset), value);
  });
  const price = result.meta?.regularMarketPrice,
    time = result.meta?.regularMarketTime;
  if (typeof price === 'number' && price > 0 && typeof time === 'number') {
    const day = exchangeDate(time, offset);
    if ([...byDate.keys()].every((d) => d <= day)) byDate.set(day, price);
  }
  return [...byDate]
    .map(([date, value]) => ({ date, value }))
    .sort((a, b) => (a.date < b.date ? -1 : 1));
}

/**
 * Daily closes from a Yahoo Finance chart response, on the exchange's local trading day (see yahooDailySeries).
 * (The plain close, not the dividend-adjusted one: this is what a holding was worth that day.)
 */
export function parseYahooCloses(body: any, symbol: string): Close[] {
  return yahooDailySeries(body, symbol, (r) => r.indicators?.quote?.[0]?.close).map(
    ({ date, value }) => ({ date, close: value }),
  );
}
