// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { lineCuts } from './walk-cuts.mjs';

const play = (seed, mean, minutes) => {
  const log = [], A = { name: 'A' }, B = { name: 'B' };
  const d = { A, B, net: { cut: (e) => log.push(['cut', e.name]), down: (e) => log.push(['down', e.name]), up: (e) => log.push(['up', e.name]) } };
  const tick = lineCuts(seed, mean);
  for (let f = 0; f < minutes * 3600; f += 8) tick(d, 8, () => {});
  return log;
};
test('a walk without WALK_CUTS keeps its line', () => assert.deepEqual(play(1, 0, 60), []));
test('both players lose it, for an instant and for a while, and every line comes back', () => {
  const log = play(7, 60, 120);
  for (const e of ['A', 'B']) for (const w of ['cut', 'down']) assert.ok(log.some((x) => x[0] === w && x[1] === e), `${w} ${e}`);
  log.forEach((x, i) => { if (x[0] === 'down' && i + 1 < log.length) assert.deepEqual(log[i + 1], ['up', x[1]]); });
  assert.ok(log.length > 60 && log.length < 260, String(log.length));
});
test('the same seed cuts at the same moments', () => assert.deepEqual(play(3, 90, 60), play(3, 90, 60)));
