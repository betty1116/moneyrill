import test from 'node:test';
import assert from 'node:assert/strict';
import { investmentLabel } from '../src/web/lib/transactions.ts';

test('labels say what happened', () => {
  const l = (type: string, subtype: string | null, quantity: string, price: string | null = null) =>
    investmentLabel({ type, subtype, quantity, price, symbol: 'VOO' });
  assert.equal(l('buy', 'buy', '10', '500'), 'Buy · 10 VOO @ $500.00');
  assert.equal(l('sell', 'sell', '-2.5', '510.1'), 'Sell · 2.5 VOO @ $510.10');
  assert.equal(l('buy', 'buy', '0'), 'Buy');
  assert.equal(l('cash', 'dividend', '0'), 'Dividend');
  assert.equal(l('cash', 'deposit', '0'), 'Deposit');
  assert.equal(l('fee', 'account fee', '0'), 'Account fee');
  assert.equal(l('fee', 'fee', '0'), 'Fee');
  assert.equal(l('transfer', 'transfer', '12'), 'Shares in');
  assert.equal(l('transfer', 'transfer', '-12'), 'Shares out');
  assert.equal(l('transfer', 'transfer', '0'), 'Transfer');
  assert.equal(l('cancel', null, '0'), 'Cancelled');
  assert.equal(l('weird_kind', null, '0'), 'Weird kind');
});
