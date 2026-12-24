import test from 'node:test';
import assert from 'node:assert/strict';
import { averageOf } from '../src/web/lib/reports.ts';

test('the history average covers finished periods, zeros included, and falls back to the partial one', () => {
  const row = (value: string, partial = false) => ({ value, partial });
  assert.equal(averageOf([]), null);
  assert.equal(averageOf([row('0.00'), row('3000.00'), row('1000.00')]), 1333.33);
  assert.equal(
    averageOf([row('100.00'), row('300.00'), row('50.00', true)]),
    200,
    'this month is not counted yet',
  );
  assert.equal(averageOf([row('50.00', true)]), 50);
  assert.equal(averageOf([row('0.10'), row('0.20')]), 0.15);
});
