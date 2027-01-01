// The public demo on Cloudflare: the Worker is the address, and one Durable Object is the server (Go as WebAssembly,
// src/server/cmd/demo-worker) with made-up data in memory. See README.md.
import { DurableObject } from 'cloudflare:workers';
import './build/wasm_exec.js';
import server from './build/server.wasm';
import database from './build/demo.db';

const MAX_BODY = 1024 * 1024;
// The only headers the server sees. It trusts X-Forwarded-*, so a visitor's own never get through.
const PASS = ['content-type', 'cookie', 'origin', 'sec-fetch-site'];

const problem = (status, error) =>
  Response.json({ error }, { status, headers: { 'Cache-Control': 'no-store' } });

export class Demo extends DurableObject {
  running = null;

  // Go starts with the first request and serves every one after it. If it ends, the next request starts it again.
  start() {
    this.running ??= new Promise((resolve, reject) => {
      const go = new Go();
      const ended = WebAssembly.instantiate(server, go.importObject).then((instance) => {
        globalThis.moneyrillDemo = {
          database: new Uint8Array(database),
          passphrase: this.env.DEMO_PASSPHRASE,
          ready: (handle) => resolve({ handle, ended }),
        };
        return go.run(instance);
      });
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
