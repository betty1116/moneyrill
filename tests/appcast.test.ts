import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { generateKeyPairSync, verify } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// A key as Sparkle keeps it: the seed, and the public key, in base64.
function key() {
  const { publicKey, privateKey } = generateKeyPairSync('ed25519');
  return {
    publicKey,
    pub: publicKey.export({ format: 'der', type: 'spki' }).subarray(-32).toString('base64'),
    seed: privateKey.export({ format: 'der', type: 'pkcs8' }).subarray(-32).toString('base64'),
  };
}
const ours = key();
const url = 'https://example.com/Moneyrill-0.2.0.dmg';

function appcast(c: { seed?: string; version?: string; notes?: string } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'appcast-'));
  try {
    writeFileSync(join(dir, 'a.dmg'), 'the download');
    writeFileSync(join(dir, 'notes.md'), c.notes ?? '- **New** things');
    return spawnSync(
      process.execPath,
      [
        'scripts/appcast.mjs',
        join(dir, 'a.dmg'),
        c.version ?? '0.2.0',
        '20270101.905',
        url,
        join(dir, 'notes.md'),
      ],
      {
        input: c.seed ?? ours.seed,
        env: { ...process.env, SPARKLE_PUBLIC_KEY: ours.pub },
        encoding: 'utf8',
      },
    );
  } finally {
    rmSync(dir, { recursive: true });
  }
}

test('the feed names the version and carries a signature the app accepts', () => {
  const { status, stdout } = appcast();
  assert.equal(status, 0);
  assert.match(stdout, /<sparkle:version>20270101\.905<\/sparkle:version>/);
  assert.match(stdout, /<sparkle:shortVersionString>0\.2\.0</);
  assert.ok(stdout.includes(`url="${url}" length="12"`));
  assert.ok(stdout.includes('<![CDATA[- **New** things]]>'));
  const signature = stdout.match(/edSignature="([^"]+)"/)![1];
  assert.ok(
    verify(null, Buffer.from('the download'), ours.publicKey, Buffer.from(signature, 'base64')),
  );
});

test('no feed with a key the app does not know, without a key, or for an odd version', () => {
  for (const c of [{ seed: key().seed }, { seed: '' }, { version: 'v0.2' }]) {
    const { status, stdout } = appcast(c);
    assert.equal(status, 1);
    assert.equal(stdout, '');
  }
});

test('notes cannot end the text they are in', () => {
  assert.ok(appcast({ notes: 'a ]]> b' }).stdout.includes('a ]]]]><![CDATA[> b'));
});

test('the feed asks for the macOS version the app needs', () => {
  const needs = readFileSync('src/app/macOS/project.yml', 'utf8').match(/macOS: '([\d.]+)'/)![1];
  assert.ok(appcast().stdout.includes(`<sparkle:minimumSystemVersion>${needs}<`));
});

test('release-notes.sh --changes gives only the section of the version', () => {
  const { status, stdout } = spawnSync('./scripts/release-notes.sh', ['--changes', '0.1.0'], {
    encoding: 'utf8',
  });
  assert.equal(status, 0);
  assert.match(stdout, /A Mac app/);
  assert.doesNotMatch(stdout, /SHA-256|## \[/);
});
