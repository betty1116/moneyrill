import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// A stub docker: VOLUMES are the volumes on "this computer", APP is the storage label of the app's container ("" for
// PostgreSQL, "none" for no container), DATABASE what check-database answers. Each call is written to calls.
const stub = `#!/bin/sh
echo "$*" >> "$CALLS"
case "$1 $2" in
  'volume inspect') case " $VOLUMES " in *" $3 "*) exit 0 ;; esac; exit 1 ;;
  'volume ls') printf '%s\\n' $VOLUMES ;;
  'container inspect') [ "$APP" != none ] || exit 1; echo "$APP" ;;
  'image inspect') case "$*" in *moneyrill.storage*) echo sqlite ;; *moneyrill.server*) echo go ;; *) echo the-id ;; esac ;;
  'run --rm') [ -n "$DATABASE" ] || { echo 'there is no database' >&2; exit 1; }; echo "$DATABASE" ;;
esac
`;

type Installation = { volumes: string; app: string; database?: string; moved?: boolean };

// deploy.sh production in a folder of its own, with move-to-sqlite.sh and the rehearsal replaced by a line of output.
function deploy(on: Installation, env: Record<string, string> = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'deploy-'));
  try {
    for (const d of ['scripts', 'bin', 'secrets', '.releases']) mkdirSync(join(dir, d));
    for (const f of ['deploy.sh', 'instance.sh', 'postgres.sh'])
      cpSync(join('scripts', f), join(dir, 'scripts', f));
    for (const f of ['move-to-sqlite.sh', 'rehearse-migrations.sh'])
      writeFileSync(join(dir, 'scripts', f), `#!/bin/sh\necho "RAN ${f} $*"\n`, { mode: 0o755 });
    writeFileSync(join(dir, 'bin', 'docker'), stub, { mode: 0o755 });
    writeFileSync(join(dir, '.env'), '');
    writeFileSync(join(dir, '.env.production'), 'INSTANCE_NAME=mine\n');
    writeFileSync(join(dir, 'secrets', 'production.key'), 'made-up');
    writeFileSync(join(dir, '.releases', 'staging-image'), 'new-image');
    writeFileSync(join(dir, '.releases', 'staging-image-id'), 'the-id');
    writeFileSync(join(dir, '.releases', 'production-image'), 'old-image');
    if (on.moved) writeFileSync(join(dir, '.releases', 'production-postgres-image'), 'old-image');
    const calls = join(dir, 'calls');
    writeFileSync(calls, '');
    const r = spawnSync('sh', ['scripts/deploy.sh', 'production', 'new-image'], {
      cwd: dir,
      encoding: 'utf8',
      env: {
        ...process.env,
        MOVE_TO_SQLITE: '',
        ...env,
        PATH: `${join(dir, 'bin')}:${process.env.PATH}`,
        CALLS: calls,
        VOLUMES: on.volumes,
        APP: on.app,
        DATABASE: on.database ?? '',
      },
    });
    const started = readFileSync(calls, 'utf8').includes('up -d --wait');
    return { status: r.status, out: r.stdout + r.stderr, started };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const old = 'mine-production_database';
const both = `${old} mine-production_data`;
const full = '{"counts":{"accounts":3,"rules":0}}';
const empty = '{"counts":{"accounts":0,"rules":0}}';

test('deploy.sh never starts beside PostgreSQL data that was not moved', () => {
  const cases: Record<string, Installation> = {
    'still on PostgreSQL': { volumes: old, app: '' },
    'its containers are gone': { volumes: old, app: 'none' },
    'a volume without a database': { volumes: both, app: 'none' },
    'an empty database, started by hand': { volumes: both, app: 'sqlite', database: empty },
    // The app ran on PostgreSQL last, so the file is out of date.
    'a file that a cut-off move left': { volumes: both, app: '', database: full, moved: true },
  };
  for (const [name, on] of Object.entries(cases)) {
    const refused = deploy(on);
    assert.notEqual(refused.status, 0, name);
    assert.match(refused.out, /MOVE_TO_SQLITE=1/, name);
    assert.doesNotMatch(refused.out, /RAN/, name);
    assert.equal(refused.started, false, name);
    const asked = deploy(on, { MOVE_TO_SQLITE: '1' });
    assert.equal(asked.status, 0, `${name}: ${asked.out}`);
    assert.match(asked.out, /RAN move-to-sqlite.sh production new-image/, name);
    assert.equal(asked.started, true, name);
  }
});

test('deploy.sh moves nothing on an installation that has moved, or never had PostgreSQL', () => {
  const cases: Record<string, Installation> = {
    moved: { volumes: both, app: 'sqlite', database: full, moved: true },
    'moved without accounts': { volumes: both, app: 'sqlite', database: empty, moved: true },
    'new since SQLite': { volumes: 'mine-production_data', app: 'sqlite', database: full },
  };
  for (const [name, on] of Object.entries(cases)) {
    const r = deploy(on, { MOVE_TO_SQLITE: '1' });
    assert.equal(r.status, 0, `${name}: ${r.out}`);
    assert.doesNotMatch(r.out, /RAN move/, name);
    assert.match(r.out, /RAN rehearse-migrations.sh new-image/, name);
    assert.equal(r.started, true, name);
  }
});

test('deploy.sh refuses a damaged database, and another installation under a new name', () => {
  const damaged = deploy({ volumes: both, app: 'sqlite' });
  assert.notEqual(damaged.status, 0);
  for (const volume of ['other-production_data', 'other-production_database']) {
    const r = deploy({ volumes: volume, app: 'none' });
    assert.notEqual(r.status, 0);
    assert.match(r.out, /this computer already has other-production/);
    assert.equal(r.started, false);
  }
});

test('the compose files run one container that owns the file', () => {
  for (const file of [
    'compose.yaml',
    'compose.production.yaml',
    'examples/compose.image.yaml',
    'examples/compose.image.production.yaml',
  ]) {
    const text = readFileSync(file, 'utf8');
    assert.doesNotMatch(text, /^ {2}(db|worker):/m, file);
    assert.match(text, /DATABASE_URL: sqlite:\/data\/moneyrill\.db/, file);
    assert.match(text, /RUN_WORKER: 'true'/, file);
    assert.match(text, /volumes: \[data:\/data\]/, file);
  }
});

test('no script deletes a volume', () => {
  for (const f of [
    'deploy',
    'ship',
    'rollback',
    'backup',
    'move-to-sqlite',
    'postgres',
    'instance',
  ])
    assert.doesNotMatch(
      readFileSync(`scripts/${f}.sh`, 'utf8').replace(/^\s*#.*$/gm, ''),
      /volume (rm|prune)|down\b.*(-v|--volumes)|system prune/,
      f,
    );
});
