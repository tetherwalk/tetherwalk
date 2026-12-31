// SPDX-License-Identifier: GPL-3.0-or-later
import test from 'node:test';
import assert from 'node:assert';
import { plan } from './branch-plan.mjs';
import { POINTS } from './branch-points.mjs';

const w = (...n) => n.map((name) => ({ name }));
const points = [
  { id: 'gym', kind: 'trainer', full: true, ways: w('won', 'lost') },
  { id: 'kid', kind: 'yesno', ways: w('yes', 'no') },
  { id: 'man', kind: 'yesno', ways: w('yes', 'no') },
];
const line = (point, kind, way, result = 'same point', cause) => ({ point, kind, way, game: 'bpre', result, cause });

test('a full point gets every way, points of one kind share theirs', () => {
  const { chosen, covered } = plan(points, []);
  assert.deepStrictEqual(chosen.map((c) => `${c.point}/${c.n}`), ['gym/0', 'gym/1', 'kid/0', 'man/1']);
  assert.deepStrictEqual(covered.map((c) => `${c.point}/${c.way}>${c.by}`), ['kid/no>man', 'man/yes>kid']);
});

test('a fault of the mod is not played again, a failure of the robot is', () => {
  const record = [line('kid', 'yesno', 'yes', 'FAIL', 'mod'), line('gym', 'trainer', 'won', 'FAIL', 'robot'), line('gym', 'trainer', 'lost')];
  const { chosen } = plan(points, record);
  assert.deepStrictEqual(chosen.map((c) => `${c.point}/${c.n}`), ['gym/0', 'man/1']);
});

test('every point of the catalogue has a kind and ways with their own names', () => {
  for (const p of POINTS) {
    assert.ok(p.kind, p.id);
    assert.strictEqual(new Set(p.ways.map((x) => x.name)).size, p.ways.length, p.id);
  }
});
