// The public demo on Cloudflare: the Worker is the address, and one Durable Object is the server (Go as WebAssembly,
// src/server/cmd/demo-worker) with made-up data. Cloudflare stops
// it after seconds without a request, so each change is saved in the object's storage. See README.md.
import { DurableObject } from 'cloudflare:workers';
import './build/wasm_exec.js';
import server from './build/server.wasm';
import database from './build/demo.db';

// A value in the storage can hold 2 MB, so the database is saved in parts.
const PART = 1024 * 1024;
const MAX_BODY = 1024 * 1024;
// The only headers the server sees. It trusts X-Forwarded-*, so a visitor's own never get through.
const PASS = ['content-type', 'cookie', 'origin', 'sec-fetch-site'];

const problem = (status, error) =>
  Response.json({ error }, { status, headers: { 'Cache-Control': 'no-store' } });

export class Demo extends DurableObject {
  running = null;

  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(
      'CREATE TABLE IF NOT EXISTS saved(part INTEGER PRIMARY KEY, demo TEXT, data BLOB)',
    );
  }

  // `demo` names the demo database a copy came from: after a new deployment the old copy no longer counts.
  load(demo) {
    const parts = this.sql
      .exec('SELECT data FROM saved WHERE demo = ? ORDER BY part', demo)
      .toArray()
      .map((row) => new Uint8Array(row.data));
    if (!parts.length) return null;
    const all = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let at = 0;
    for (const p of parts) {
      all.set(p, at);
      at += p.length;
    }
    return all;
  }

  save(demo, all) {
    this.ctx.storage.transactionSync(() => {
      this.sql.exec('DELETE FROM saved');
      for (let i = 0; i * PART < all.length; i++)
        this.sql.exec(
          'INSERT INTO saved(part, demo, data) VALUES(?, ?, ?)',
          i,
          demo,
          all.slice(i * PART, (i + 1) * PART).buffer,
        );
    });
  }

  // Go starts with the first request and serves every one after it. If it ends, the next request starts it again.
  start() {
    this.running ??= new Promise((resolve, reject) => {
      const go = new Go();
      const ended = (async () => {
        const hash = await crypto.subtle.digest('SHA-256', database);
        const demo = btoa(String.fromCharCode(...new Uint8Array(hash)));
        const instance = await WebAssembly.instantiate(server, go.importObject);
        globalThis.moneyrillDemo = {
          database: new Uint8Array(database),
          saved: this.load(demo),
          save: (all) => {
            try {
              this.save(demo, all);
            } catch (e) {
              console.error('demo.save', e.message); // the change still counts until the next restart
            }
          },
          passphrase: this.env.DEMO_PASSPHRASE,
          ready: (handle) => resolve({ handle, ended }),
        };
        return go.run(instance);
      })();
      const over = () => {
        this.running = null;
        reject(new Error('The demo server stopped'));
      };
      ended.then(over, over);
    });
    return this.running;
  }

  async fetch(request) {
    const { pathname, search } = new URL(request.url);
    const headers = PASS.filter((h) => request.headers.has(h)).map((h) => [
      h,
      request.headers.get(h),
    ]);
    headers.push(['X-Forwarded-Proto', 'https']);
    headers.push(['X-Forwarded-For', request.headers.get('CF-Connecting-IP') ?? 'unknown']);
    const body = await request.text();
    try {
      const { handle, ended } = await this.start();
      const answer = await Promise.race([
        handle(request.method, pathname + search, headers, body),
        ended.then(() => null),
      ]);
      if (answer) return new Response(answer.body, answer);
    } catch (e) {
      console.error('demo.failed', e.message);
    }
    return problem(503, 'The demo is restarting. Try again in a moment.');
  }
}

export default {
  fetch(request, env) {
    if (!env.DEMO_PASSPHRASE) return problem(503, 'The demo has no passphrase yet');
    const length = Number(request.headers.get('Content-Length') ?? (request.body ? NaN : 0));
    if (!(length <= MAX_BODY)) return problem(413, 'Request body is too large');
    return env.DEMO.get(env.DEMO.idFromName('demo')).fetch(request);
  },
};
