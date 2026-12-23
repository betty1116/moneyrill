import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';

// scripts/verify.sh picks its checks from the changed files.
const checks = (...files: string[]) => {
  const r = spawnSync('bash', ['scripts/verify.sh', '--checks'], {
    input: files.map((f) => f + '\n').join(''),
    encoding: 'utf8',
  });
  assert.equal(r.status, 0, r.stderr);
  return r.stdout.trim().split('\n').filter(Boolean).join(' ');
};

test('documentation alone needs only the format check', () => {
  assert.equal(checks(), '');
  assert.equal(checks('README.md', 'docs/specs/README.md', 'ios/README.md'), 'secrets docs');
});

test('anything else gets the UI checks, and what its own part needs', () => {
  const cases: Record<string, string> = {
    'src/App.tsx': 'secrets ui',
    'scripts/ship.sh': 'secrets ui',
    'a-new-kind-of-file': 'secrets ui',
    'server-go/internal/syncer/worker.go': 'secrets ui server',
    'embed.go': 'secrets ui server',
    'server-go/internal/readapi/x.go': 'secrets ui server iphone', // the apps read these answers
    'server-go/migrations-sqlite/002_x.sql': 'secrets ui server mac',
    'go.mod': 'secrets ui server image mac',
    Dockerfile: 'secrets ui image',
    'macos/Moneyrill/Backend.swift': 'secrets ui mac',
    'ios/UITests/HomeTests.swift': 'secrets ui iphone',
    'ios/App/Model/AppModel.swift': 'secrets ui iphone mac', // shared by both apps
  };
  for (const [file, want] of Object.entries(cases)) assert.equal(checks(file), want, file);
});

test('a change is checked for all of its files, whatever their order', () => {
  const files = ['README.md', 'Dockerfile', 'ios/App/A.swift', 'server-go/internal/db/db.go'];
  const want = 'secrets ui server image iphone mac';
  assert.equal(checks(...files), want);
  assert.equal(checks(...files.reverse()), want);
});
