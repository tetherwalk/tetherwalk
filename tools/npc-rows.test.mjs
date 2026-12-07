// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of tools/npc-rows.mjs (the story rows whose scene uses a self-moving NPC.md 2 and 6.2) and of the
// NPC_DIFF check of harness/lib/invariants.mjs. The ROM checks need the dump of that ROM and are skipped without it.
// Run: node --test tools/
import test from 'node:test';
import { spawnSync } from 'node:child_process';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { moverTypes, walkerRows } from './npc-rows.mjs';
import { findRom, readRoms, loadGame } from './story-lib.mjs';
import { scan } from './story-scan.mjs';
// invariants.mjs reads the active ROM; under a COOP_PATCH whose record is not playable yet it refuses without the bench unlock,
// which this test does not need (npcDiff is a pure function). A failed import stays failed, so a child process finds the record
// the error names and the unlock is set before the first import here.
if (process.env.COOP_PATCH && !process.env.COOP_BENCH_UNLOCK) {
  const probe = spawnSync(process.execPath, ['--input-type=module', '-e', "await import('./harness/lib/addr.mjs')"], { cwd: new URL('..', import.meta.url), encoding: 'utf8' });
  const id = /COOP_BENCH_UNLOCK=(\w+)/.exec(probe.stderr || '')?.[1];
  if (id) process.env.COOP_BENCH_UNLOCK = id;
}
const { npcDiff } = await import('../harness/lib/invariants.mjs');

const rec = (id) => readRoms().find((r) => r.id === id);
// the ROM checks also need the generated story data, which the public export does not carry
const noStory = existsSync(new URL('../lua/data/storyscan.lua', import.meta.url)) ? false : 'lua/data/storyscan.lua is not in this tree (generated data, not exported)';
const romOf = (id) => { try { return findRom(rec(id)); } catch { return null; } };

test('moverTypes: wander, rotate, shuttle and sequence, not look or static', () => {
  const t = moverTypes(rec('bpee'));
  for (const id of [0x02, 0x06, 0x17, 0x19, 0x1D, 0x34]) assert.ok(t.has(id), `0x${id.toString(16)}`);
  for (const id of [0x00, 0x01, 0x07, 0x0D, 0x35]) assert.ok(!t.has(id), `0x${id.toString(16)}`);
});

for (const id of ['bpee', 'bpes']) {
  test(`walkerRows ${id}: the 25 rows of the design, with the Slateport Captain's three actors`, { skip: noStory || (!romOf(id) && 'no ROM dump') }, () => {
    const g = loadGame(id);
    const rows = walkerRows(g, scan(g).rows.filter((r) => r.core));
    assert.equal(rows.size, 25);
    assert.deepEqual(rows.get('SlateportCity_EventScript_CaptStern'), [1, 2, 3]);
    assert.deepEqual(rows.get('LittlerootTown_EventScript_Twin'), [1]);
  });
}

const actor = (x, y, d, px = x, py = y) => ({ x, y, d, px, py });
const tick = (a, b, busyA, busyB) => ({ a: { 1: a }, b: { 1: b }, busyA, busyB });

test('npcDiff: the follower stands where the asker stood since its scene began', () => {
  // A asks at tick 1; the NPC walks (5,5) -> (6,5) in A; B (the follower) goes busy at tick 2 on (5,5): the tile A left
  const h = [tick(actor(5, 5, 1), actor(5, 5, 1), false, false), tick(actor(5, 5, 1), actor(5, 5, 1), true, false),
    tick(actor(6, 5, 4, 5, 5), actor(5, 5, 1), true, true)];
  assert.deepEqual(npcDiff(h), []);
});

test('npcDiff: a tile the asker never stood on in that stretch is NPC_DIFF', () => {
  const h = [tick(actor(5, 5, 1), actor(5, 5, 1), false, false), tick(actor(5, 5, 1), actor(5, 5, 1), true, false), tick(actor(5, 5, 1), actor(9, 9, 1), true, true)];
  assert.deepEqual(npcDiff(h), ['NPC_DIFF:1']);
});

test('npcDiff: the asker B is read the other way round', () => {
  const h = [tick(actor(5, 5, 1), actor(5, 5, 1), false, false), tick(actor(5, 5, 1), actor(5, 5, 1), false, true), tick(actor(5, 5, 1), actor(7, 5, 1), true, true)];
  assert.deepEqual(npcDiff(h, { asker: 'B' }), []);
  assert.deepEqual(npcDiff(h, { asker: 'A' }), ['NPC_DIFF:1']);
});

test('npcDiff: a facing must be one the asking actor had; two talkers skip it', () => {
  const h = [tick(actor(5, 5, 1), actor(5, 5, 1), false, false), tick(actor(5, 5, 1), actor(5, 5, 1), true, false), tick(actor(5, 5, 2), actor(5, 5, 3), true, true)];
  assert.deepEqual(npcDiff(h), ['NPC_DIFF:1:face']);
  assert.deepEqual(npcDiff(h, { face: false }), []);
  h[2].b[1] = actor(5, 5, 1);
  assert.deepEqual(npcDiff(h), []);
});

test('npcDiff: the follower\'s NPC may face the follower\'s own player (its own scene\'s faceplayer)', () => {
  // B, the asker, stands south of the NPC at (5,6) and its NPC faces south (1); A, the follower, stands west at (4,5) and its own
  // scene turned the NPC west (3)
  const h = [tick(actor(5, 5, 1), actor(5, 5, 1), false, false), tick(actor(5, 5, 1), actor(5, 5, 1), false, true),
    { ...tick(actor(5, 5, 3), actor(5, 5, 1), true, true), pa: { x: 4, y: 5 }, pb: { x: 5, y: 6 } }];
  assert.deepEqual(npcDiff(h, { asker: 'B' }), []);
  h[2].pa = { x: 5, y: 4 }; // A north of the NPC: west is neither B's facing nor towards A
  assert.deepEqual(npcDiff(h, { asker: 'B' }), ['NPC_DIFF:1:face']);
  delete h[2].pa; // no player tile recorded: the old rule
  assert.deepEqual(npcDiff(h, { asker: 'B' }), ['NPC_DIFF:1:face']);
});

test('npcDiff: nothing to compare until both games lost control', () => {
  assert.deepEqual(npcDiff([tick(actor(5, 5, 1), actor(7, 7, 1), true, false)]), []);
  assert.deepEqual(npcDiff([]), []);
});
