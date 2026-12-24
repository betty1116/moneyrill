import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { golden, GOLDEN_PATH } from './ios-golden.ts';

// The Docker image leaves src/app/ out, so there is nothing to compare there.
const skip = existsSync(new URL('../src/app', import.meta.url)) ? false : 'no src/app/ folder here';

test('the iOS golden values match the web calculations', { skip }, () => {
  assert.ok(
    readFileSync(GOLDEN_PATH, 'utf8') === golden(),
    'golden.json is out of date: run  npx tsx tests/ios-golden.ts',
  );
});
