// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { nextPick } from './walk-menus.mjs';

test('the choice of three reaches a place of the other column', () => {
  // places 2 and 4 chosen, 0 fallen: only 1, 3 and 5 are open, and DOWN goes round 0 2 4 for ever
  assert.equal(nextPick(2, [1, 3, 5], true), 'RIGHT');
  assert.equal(nextPick(3, [1, 3, 5], true), 'A');
  assert.equal(nextPick(5, [0, 2], true), 'LEFT');
  assert.equal(nextPick(0, [2, 3], true), 'DOWN');
  assert.equal(nextPick(6, [1], true), 'DOWN');
});

test('one list down is enough on the games of one column', () => {
  assert.equal(nextPick(2, [1, 3], false), 'DOWN');
});
