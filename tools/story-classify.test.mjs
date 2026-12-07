// SPDX-License-Identifier: GPL-3.0-or-later

// The story classification tallies (tools/story-classify.mjs) and the gym reader's pure shape: no ROM needed.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { classify, markdown } from './story-classify.mjs';
import { pairUp, KIND } from './gen-pairs.mjs';

const row = (o) => ({ core: true, mapKey: '1.1', map: 'M', src: 'npc', family: 'F1a', risk: 'OK', reasons: [], addr: 0x08000000, ...o });
const root = (o, unknown = []) => ({ mapKey: '1.1', map: 'M', src: 'npc', addr: 0x08001000, f: { unknown: new Set(unknown), unknownAt: [] }, ...o });

test('every row with a family and a risk is classified', () => {
  const res = { rows: [row({}), row({ family: 'F3', risk: 'DIVERGE', reasons: ['NOT_IN_TABLE'], addr: 2 })], all: [root({})] };
  const c = classify(res, [{ key: '1.1' }, { key: '1.2' }]);
  assert.equal(c.maps, 2); assert.equal(c.rows, 2); assert.equal(c.flagged, 1);
  assert.deepEqual(c.unclassified, []);
  assert.equal(c.byFamily.get('F3'), 1); assert.equal(c.byReason.get('NOT_IN_TABLE'), 1);
});

test('a row with no family or no risk is unclassified', () => {
  const res = { rows: [row({ family: undefined, label: 'X' }), row({ risk: undefined, addr: 5 })], all: [] };
  assert.equal(classify(res, []).unclassified.length, 2);
});

test('a stray root needs an annotation by its address', () => {
  const res = { rows: [], all: [root({}, [0xE5]), root({ addr: 0x08002000 })] };
  const bare = classify(res, []);
  assert.equal(bare.strayRoots.length, 1); assert.equal(bare.unannotated.length, 1);
  const noted = classify(res, [], { 0x08001000: 'a text blob the decoder cannot cross' });
  assert.equal(noted.unannotated.length, 0);
  assert.match(markdown('x', noted), /text blob/);
  assert.match(markdown('x', bare), /UNANNOTATED/);
});

// gen-pairs rule 2b: a game that lists its gyms (a hack)
const trainer = (id, n, map = 'M') => ({ name: `T${id}`, id, cls: 'C', map, x: id, y: 0, double: false, n, prize: 1, partner: 0, kind: KIND.ALONE });
const P = { boss: [], leaderClass: 'TRAINER_CLASS_LEADER' };

test('a listed gym pairs its leader with its lowest trainer and keeps its members out of the other rules', () => {
  const rows = [trainer(1, 3), trainer(2, 1), trainer(3, 1), trainer(4, 1), trainer(5, 1)];
  pairUp(rows, { ...P, gyms: [{ leaders: [1], trainers: [2, 3] }] });
  const by = (id) => rows.find((r) => r.id === id);
  assert.equal(by(1).kind, KIND.LEADER); assert.equal(by(1).partner, 2);
  assert.equal(by(2).kind, KIND.ALONE); assert.equal(by(3).kind, KIND.ALONE);
  assert.equal(by(4).partner, 5); // the free trainers still pair
});

test('a full-team leader of a listed gym goes alone', () => {
  const rows = [trainer(1, 6), trainer(2, 1)];
  pairUp(rows, { ...P, gyms: [{ leaders: [1], trainers: [2] }] });
  assert.equal(rows[0].kind, KIND.LEADER_ALONE); assert.equal(rows[0].partner, 0);
});
