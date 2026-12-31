// SPDX-License-Identifier: GPL-3.0-or-later
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';

// Erika's five are Grass: each player catches a Fire one before the S.S. Anne, trains it with the rest and leads with it against her,
// and leaves it in the PC afterwards
const CODE = `const { leagueLegs } = await import('./walk-league.mjs'), { rr41League } = await import('./walk-rr41.mjs');
console.log(JSON.stringify(rr41League(leagueLegs()).map((l) => ({ id: l.id, first: l.first, against: l.against, caught: l.list.flatMap((s) => s.catch ?? []), pc: l.list.filter((s) => s.menus?.id === 'pc').length, wary: l.wary, nurse: l.list.findIndex((s) => s.heal && !s.fights), steps: l.list.length, mend: l.list.findIndex((s) => s.mend) }))));`;
const legs = (env) => JSON.parse(execFileSync(process.execPath, ['--input-type=module', '-e', CODE],
  { cwd: import.meta.dirname, encoding: 'utf8', env: { ...process.env, WALK_HELP: '', WALK_CANDY: '', ...env } }).trim().split('\n').at(-1));
const FIRE = 1143, YOUNG = 1142;

test('both players lead against Erika with the Fire one caught on Route 6, after a loss too', () => {
  const all = legs(), by = (id) => all.find((l) => l.id === id), erika = by('erika');
  assert.deepEqual(by('ss-anne').caught, [YOUNG, FIRE]);
  assert.deepEqual(erika.against[417].map((three) => three[0]), [FIRE, FIRE]);
  assert.deepEqual(erika.first, erika.against[417]);
  assert.equal(erika.pc, 2);
});

test('from the catch until Erika the threes of before go in, never the new one', () => {
  const all = legs(), from = all.findIndex((l) => l.id === 'ss-anne'), to = all.findIndex((l) => l.id === 'train-erika');
  assert.ok(from >= 0 && to > from);
  for (const leg of all.slice(from, to)) for (const three of leg.first) assert.ok(three.length > 3 && !three.includes(FIRE) && !three.includes(YOUNG), leg.id);
});

test('her trainers beaten, the pair is healed before her, and her battle is thought over with the explosion known', () => {
  const erika = legs().find((l) => l.id === 'erika');
  assert.equal(erika.nurse, erika.steps - 5); // (then she, the center and the two visits to the PC)
  assert.deepEqual(erika.wary, { blast: true, full: true });
});

test('both leave the captain of the S.S. Anne whole', () => {
  const anne = legs().find((l) => l.id === 'ss-anne');
  assert.equal(anne.mend, anne.steps - 4);
});

test('with the memory help nothing is caught and no three is set for her', () => {
  const all = legs({ WALK_HELP: '1' });
  assert.deepEqual(all.find((l) => l.id === 'ss-anne').caught, []);
  assert.equal(all.find((l) => l.id === 'erika').against, undefined);
});
