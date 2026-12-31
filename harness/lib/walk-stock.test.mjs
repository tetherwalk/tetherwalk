// SPDX-License-Identifier: GPL-3.0-or-later
import test from 'node:test';
import assert from 'node:assert/strict';
import { exchange, spare } from './walk-stock.mjs';

const mon = (species, level, ...moves) => ({ species, level, moves });
const keep = [3, 131, 1247];

test('a full party leaves the lowest one that is not of the team', () => {
  assert.equal(spare([mon(3, 69, 15), mon(586, 71), mon(470, 70), mon(1285, 63), mon(131, 62, 57), mon(1247, 50)], keep), 1285);
});

test('the only one that knows an HM stays, and leaves once another knows it', () => {
  assert.equal(spare([mon(9, 67), mon(470, 60, 15), mon(458, 66), mon(131, 63, 57)], keep), 458);
  assert.equal(spare([mon(9, 67), mon(470, 60, 15), mon(458, 66), mon(131, 63, 57, 15)], keep), 470);
});

test('nobody is left where the whole party is wanted', () => {
  assert.equal(spare([mon(3, 69), mon(131, 62), mon(1247, 50)], keep), null);
});

test('two of the party change what they hold by way of something from the bag, and nothing is done twice', () => {
  const party = [{ species: 1255, item: 678 }, { species: 1258, item: 199 }];
  assert.deepEqual(exchange(party, 678, 1258, 1255, 24), [[24, 1255], [678, 1258], [199, 1255]]);
  assert.deepEqual(exchange([{ species: 1255, item: 199 }, { species: 1258, item: 678 }], 678, 1258, 1255, 24), []);
  assert.deepEqual(exchange([{ species: 1255, item: 678 }, { species: 1258, item: 0 }], 678, 1258, 1255, 24), [[24, 1255], [678, 1258]]);
  assert.deepEqual(exchange([{ species: 1255, item: 678 }], 678, 1258, 1255, 24), []);
});
