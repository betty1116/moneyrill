import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

// server-go/testdata/from-go.json holds made-up values written by the Go server's code
// (go test ./server-go/internal/compat -update). The Node server must read them: the Go server is meant to replace it
// on the same database, so tokens and the passphrase must keep working in both directions.
const fx = JSON.parse(
  fs.readFileSync(new URL('../server-go/testdata/from-go.json', import.meta.url), 'utf8'),
);

test('a token encrypted by the Go server decrypts in the Node server', async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'go-compat-'));
  process.env.KEY_FILE = path.join(dir, 'token.key');
  fs.writeFileSync(process.env.KEY_FILE, fx.tokenKeyHex + '\n');
  try {
    const { decrypt } = await import('../server/services/token-crypto.ts');
    assert.equal(decrypt(fx.encryptedToken), fx.token);
  } finally {
    fs.rmSync(dir, { recursive: true });
  }
});

test('a passphrase hashed by the Go server verifies in the Node server', async () => {
  const { verifyPassphrase } = await import('../server/auth/passphrase.ts');
  assert.ok(await verifyPassphrase(fx.passphrase, fx.passphraseRecord));
  assert.ok(!(await verifyPassphrase(fx.passphrase + 'x', fx.passphraseRecord)));
});
