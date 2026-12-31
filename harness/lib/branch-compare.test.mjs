// SPDX-License-Identifier: GPL-3.0-or-later
import test from 'node:test';
import assert from 'node:assert';
import { differ, verdict } from './branch-compare.mjs';

const side = (over = {}) => ({ story: ['f1', 'v2=3'], bag: ['items:4:1'], money: 3000, party: [1], ...over });

test('equal fingers are the same point', () => {
  assert.strictEqual(verdict(true, differ({ A: side(), B: side() }, { A: side(), B: side() })), 'same point');
});

test('a declared difference is its own line, any other is DIFFERENT', () => {
  const ref = { A: side(), B: side() }, got = { A: side({ money: 1500 }), B: side({ story: ['f1'] }) };
  const d = differ(ref, got, ['money']);
  assert.deepStrictEqual(d.legit, ['A money +1500 -3000']);
  assert.deepStrictEqual(d.other, ['B story -v2=3']);
  assert.strictEqual(verdict(true, d), 'DIFFERENT');
  assert.strictEqual(verdict(true, differ(ref, { A: side({ money: 1500 }), B: side() }, ['money'])), 'own line');
  assert.strictEqual(verdict(false, d), 'FAIL');
});
