// Writes server-go/testdata/from-node.json: values made by the Node server's own code (made-up key, token and
// passphrase), so the Go tests can prove they read what Node wrote. Run: npx tsx tests/gen-go-fixtures.ts
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

const key = '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff';
const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'go-fixtures-'));
process.env.KEY_FILE = path.join(dir, 'token.key');
fs.writeFileSync(process.env.KEY_FILE, key + '\n');
const { encrypt } = await import('../server/services/token-crypto.ts');
const { hashPassphrase } = await import('../server/auth/passphrase.ts');

const token = 'access-sandbox-0000-made-up-token';
const passphrase = 'correct horse battery staple, ünïcode ＡＢＣ';
const out = {
  note: 'Made-up values written by the Node server code. Regenerate with: npx tsx tests/gen-go-fixtures.ts',
  tokenKeyHex: key,
  token,
  encryptedToken: encrypt(token),
  passphrase,
  passphraseRecord: await hashPassphrase(passphrase),
};
fs.rmSync(dir, { recursive: true });
const file = new URL('../server-go/testdata/from-node.json', import.meta.url);
fs.writeFileSync(file, JSON.stringify(out, null, 2) + '\n');
console.log('wrote', file.pathname);
