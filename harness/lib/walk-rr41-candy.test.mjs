// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { evened } from './walk-rr41.mjs';

// Radical Red's legs with candies and without: a training by candies stands where the one in the grass stood, so the steps the hack
// puts by their place fall on the same ones
const CODE = `const { leagueLegs } = await import('./walk-league.mjs'), { rr41League } = await import('./walk-rr41.mjs');
console.log(JSON.stringify(rr41League(leagueLegs()).map((l) => [l.id, l.list.filter((step) => step.fights || step.candies).length])));`;
const legs = (candy) => new Map(JSON.parse(execFileSync(process.execPath, ['--input-type=module', '-e', CODE],
  { cwd: import.meta.dirname, encoding: 'utf8', env: { ...process.env, WALK_HELP: '', WALK_CANDY: candy } }).trim().split('\n').at(-1)));

test('Blaine\'s gym in Radical Red has no training left in it, in the grass or by candies', () => {
  assert.equal(legs('').get('blaine'), 0);
  assert.equal(legs('1').get('blaine'), 0);
});

test('after a lost League all six go up to the best of the pair, and nothing is asked before a loss or under the cap', () => {
  const step = evened(3), ctx = { me: [{}, {}] }, six = (...l) => ({ party: l.map((level) => ({ level })) });
  assert.equal(step.until(six(88, 91, 88), 0, ctx), true); // (no loss yet)
  assert.equal(step.until(six(88, 88, 88), 1, ctx), true);
  for (const me of ctx.me) me.losses = 1;
  assert.equal(step.until(six(91, 91, 88), 0, ctx), false);
  assert.equal(step.until(six(88, 88, 88), 1, ctx), false);
  assert.equal(step.candies.to(ctx, 1), 91);
  assert.equal(step.until(six(91, 91, 91), 1, ctx), true);
  const same = { me: [{ losses: 2 }, { losses: 2 }] };
  assert.equal(step.until(six(88, 88, 88), 0, same), true);
});
