// The disposable database of tests/integration.ts, behind one query(): PostgreSQL, or SQLite for sqlite:/path/to/file.
// The SQL is written once for both. A decimal is stored as text with fixed decimals (dec, shares), and read with
// CAST(x AS text) and Number().
import { DatabaseSync } from 'node:sqlite';
import pg from 'pg';

export type Query = (sql: string, args?: unknown[]) => Promise<{ rows: any[] }>;

export function openDatabase(url: string): { query: Query; end: () => Promise<void> } {
  if (!url.startsWith('sqlite:')) {
    const pool = new pg.Pool({ connectionString: url });
    return { query: (sql, args) => pool.query(sql, args), end: () => pool.end() };
  }
  const db = new DatabaseSync(url.slice('sqlite:'.length));
  // The server and the step helper write to the same file.
  db.exec('PRAGMA busy_timeout=10000; PRAGMA foreign_keys=1');
  const value = (v: unknown) =>
    typeof v === 'boolean'
      ? Number(v)
      : v instanceof Date
        ? v.toISOString().replace('Z', '000Z')
        : v;
  return {
    query: async (sql, args = []) => {
      const named = Object.fromEntries(args.map((v, i) => ['$' + (i + 1), value(v)]));
      return { rows: db.prepare(sql).all(named as Record<string, any>) };
    },
    end: async () => db.close(),
  };
}

/** Money, a price or a close as the database stores it. */
export const dec = (n: number | string) => Number(n).toFixed(8);
/** A number of shares as the database stores it. */
export const shares = (n: number) => n.toFixed(12);
/** The UTC date n days ago. */
export const daysBack = (n: number) =>
  new Date(Date.now() - n * 86_400_000).toISOString().slice(0, 10);
