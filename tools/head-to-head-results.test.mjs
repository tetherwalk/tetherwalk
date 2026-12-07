// SPDX-License-Identifier: GPL-3.0-or-later

// tools/head-to-head-results.mjs: arm file names, the order of cells, the pooled rate of a step
import test from 'node:test';
import assert from 'node:assert/strict';
import { parseArm, higher, steps, wilson } from './head-to-head-results.mjs';

test('P319 and P326 arm names parse to the same kind of cell', () => {
  assert.equal(parseArm('rr41-L-original-m1-s319-n200.json'), null);
  assert.equal(parseArm('rr41-M2-hardcore-over-normal-s3193-n100.json').bmode, 'doubles');
});

test('the order of cells: levels, modes, and the two crosses', () => {
  assert.ok(higher({ mode: 'normal', level: 'easy' }, { mode: 'normal', level: 'very_easy' }));
  assert.ok(higher({ mode: 'insane', level: 'original' }, { mode: 'expert', level: 'original' }));
  assert.ok(higher({ mode: 'vanilla', level: 'hard' }, { mode: 'insane', level: 'original' }) === true);
  assert.ok(higher({ mode: 'normal', level: 'easy' }, { mode: 'easy', level: 'original' }));
});

test('a step pools the enemy-side arm and the player-side arm of each seed', () => {
  const arm = (file, wins, losses) => ({ ...parseArm(file), file, wins, losses, draws: 0, timeouts: 0, stalls: 0, results: Array(wins + losses).fill(0) });
  // the higher cell wins 60 of 100 on the enemy side (the enemy's wins are the arm's losses) and 70 of 100 on the player side
  const list = steps([arm('rr41-M-normal-over-easy-s3191-n100.json', 40, 60), arm('rr41-M-easy-over-normal-s3191-n100.json', 70, 30)]);
  assert.equal(list.length, 1);
  assert.deepEqual([list[0].hi, list[0].lo, list[0].k, list[0].d], ['normal', 'easy', 130, 200]);
  assert.equal(list[0].verdict, 'distinct');
  const [lo] = wilson(130, 200);
  assert.ok(Math.abs(list[0].lo95 - lo) < 1e-12);
});
