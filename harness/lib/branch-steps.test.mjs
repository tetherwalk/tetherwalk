import test from 'node:test';
import assert from 'node:assert/strict';
import { gentlest } from './branch-steps.mjs';

const m = (id, power, pp = 10) => ({ id, power, pp });

test('the lost battle takes the move that hurts least, and no healing one while another is left', () => {
  assert.equal(gentlest([m(75, 55), m(33, 35), m(73, 0), m(45, 0)]), 3);
  assert.equal(gentlest([m(75, 55), m(33, 35), m(73, 0), m(235, 0)]), 1);
  assert.equal(gentlest([m(75, 55), m(45, 0, 0), m(0, 0, 0), m(0, 0, 0)]), 0);
});
