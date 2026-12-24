import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// Without git's own variables: in the commit hook GIT_DIR names this repository, and the git commands below would act on it.
const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith('GIT_')));

type Case = { rehearsal?: 'PASS' | 'FAIL'; ahead?: boolean; dirty?: boolean; first?: boolean };

// install-local.sh in a repository of its own, with the build and the Mac's tools replaced. The new app's server only
// answers rehearsal-check, and changes the database it is given, as a migration would.
function install(c: Case = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'install-'));
  try {
    const repo = join(dir, 'repo');
    const bin = join(dir, 'bin');
    const app = join(dir, 'Applications', 'Moneyrill.app');
    const db = join(dir, 'support', 'production', 'db');
    for (const d of [join(repo, 'src/app/macOS'), join(repo, 'src/app/scripts'), bin, app, db])
      mkdirSync(d, { recursive: true });
    const script = (path: string, body: string) =>
      writeFileSync(path, `#!/bin/bash\n${body}\n`, { mode: 0o755 });
    for (const f of ['install-local.sh', 'rehearse-update.sh'])
      cpSync(join('src/app/scripts', f), join(repo, 'src/app/scripts', f));
    script(
      join(repo, 'src/app/scripts/release-mac.sh'),
      'cd "$(dirname "$0")/../macOS" && mkdir -p build/release && touch build/release/Moneyrill-1.dmg && echo BUILT',
    );
    writeFileSync(join(repo, '.gitignore'), 'src/app/macOS/build/\n');
    script(
      join(bin, 'hdiutil'),
      `[ "$1" = attach ] || exit 0
for last; do :; done
r="$last/Moneyrill.app/Contents/Resources"
mkdir -p "$r" && echo new > "$last/Moneyrill.app/version"
printf '%s\\n' '#!/bin/bash' 'echo migrated >> "\${DATABASE_URL#sqlite:}"' 'echo "{\\"result\\":\\"${c.rehearsal ?? 'PASS'}\\"}"' > "$r/moneyrill-server"
chmod +x "$r/moneyrill-server"`,
    );
    script(join(bin, 'open'), 'echo "OPENED $(cat "$1/version")"');
    script(join(bin, 'pgrep'), 'exit 1');
    script(join(bin, 'lsof'), 'exit 1');
    script(join(bin, 'curl'), 'exit 0');
    writeFileSync(join(app, 'version'), 'old\n');
    writeFileSync(join(db, 'moneyrill.db'), 'data\n');
    if (c.first) {
      rmSync(app, { recursive: true });
      rmSync(join(dir, 'support'), { recursive: true });
    }
    const git = (...a: string[]) => {
      const r = spawnSync('git', ['-c', 'user.name=t', '-c', 'user.email=t@example.test', ...a], {
        cwd: repo,
        encoding: 'utf8',
        env,
      });
      assert.equal(r.status, 0, r.stderr);
    };
    spawnSync('git', ['init', '-q', '--bare', join(dir, 'origin.git')], { env });
    git('init', '-q', '-b', 'main');
    git('add', '-A');
    git('commit', '-q', '-m', 'one');
    git('remote', 'add', 'origin', join(dir, 'origin.git'));
    git('push', '-q', 'origin', 'main');
    if (c.ahead) git('commit', '-q', '--allow-empty', '-m', 'not merged');
    if (c.dirty) writeFileSync(join(repo, 'left-over'), '');
    const r = spawnSync('bash', ['src/app/scripts/install-local.sh'], {
      cwd: repo,
      encoding: 'utf8',
      env: {
        ...env,
        PATH: `${bin}:${env.PATH}`,
        APP: app,
        SUPPORT_DIR: join(dir, 'support'),
      },
    });
    const read = (...p: string[]) =>
      existsSync(join(...p)) ? readFileSync(join(...p), 'utf8').trim() : null;
    return {
      status: r.status,
      out: r.stdout + r.stderr,
      installed: read(app, 'version'),
      previous: read(repo, 'src/app/macOS/build', 'previous', 'Moneyrill.app', 'version'),
      database: read(db, 'moneyrill.db'),
      copy: read(db, 'before-update', 'moneyrill.db'),
      files: existsSync(db) ? readdirSync(db).sort() : [],
    };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test('install-local.sh rehearses on a copy, keeps the way back, then installs', () => {
  const r = install();
  assert.equal(r.status, 0, r.out);
  assert.equal(r.installed, 'new');
  assert.equal(r.previous, 'old');
  assert.equal(r.database, 'data'); // the live database was only read
  assert.equal(r.copy, 'data'); // and the copy kept is from before the migration
  assert.deepEqual(r.files, ['before-update', 'moneyrill.db']);
  assert.match(r.out, /OPENED new/);
});

test('install-local.sh installs on a Mac that never had Moneyrill', () => {
  const r = install({ first: true });
  assert.equal(r.status, 0, r.out);
  assert.equal(r.installed, 'new');
  assert.equal(r.previous, null);
  assert.match(r.out, /OPENED new/);
});

test('install-local.sh changes nothing when the rehearsal fails', () => {
  const r = install({ rehearsal: 'FAIL' });
  assert.notEqual(r.status, 0);
  assert.equal(r.installed, 'old');
  assert.equal(r.database, 'data');
  assert.deepEqual(r.files, ['moneyrill.db']);
  assert.match(r.out, /OPENED old/);
});

test('install-local.sh builds only a clean origin/main', () => {
  for (const c of [{ ahead: true }, { dirty: true }]) {
    const r = install(c);
    assert.notEqual(r.status, 0);
    assert.equal(r.installed, 'old');
    assert.doesNotMatch(r.out, /BUILT|OPENED/);
  }
});
