// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of tools/npc-classes.mjs and tools/npc-scan.mjs (the NPC inventory). The unit checks run
// everywhere; the ROM checks need the dump of that ROM (found by SHA-1 like tools/story-scan.test.mjs does) and are skipped without it.
// Run: node --test tools/
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { classOf, parseMovementTypes, groupTypes, renderLua, CLASSES, SYNCED } from './npc-classes.mjs';
import { parseClasses, loadClasses, readObjects, inventory, isItemBall, TEMPLATE_SIZE, T } from './npc-scan.mjs';
import { findRom, readRoms, loadGame, readers, GBA } from './story-lib.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const dataFile = (rel) => readFileSync(join(here, '..', 'lua', 'data', rel), 'utf8');
const rec = (id) => readRoms().find((r) => r.id === id);
// the ROM checks also need the generated story data, which the public export does not carry
const noStory = existsSync(join(here, '..', 'lua', 'data', 'storyscan.lua')) ? false : 'lua/data/storyscan.lua is not in this tree (generated data, not exported)';
const romOf = (id) => { try { return findRom(rec(id)); } catch { return null; } };

test('classOf: the class comes from the pret name', () => {
  const c = {
    LOOK_AROUND: 'look', FACE_DOWN_AND_UP: 'look', FACE_DOWN_UP_AND_LEFT: 'look', FACE_UP_LEFT_AND_RIGHT: 'look',
    WANDER_AROUND: 'wander', WANDER_LEFT_AND_RIGHT: 'wander', WANDER_AROUND_SLOWER: 'wander',
    ROTATE_CLOCKWISE: 'rotate', WALK_UP_AND_DOWN: 'shuttle', WALK_RIGHT_AND_LEFT: 'shuttle',
    WALK_SEQUENCE_UP_RIGHT_LEFT_DOWN: 'sequence', COPY_PLAYER: 'copy', COPY_PLAYER_CLOCKWISE_IN_GRASS: 'copy',
    NONE: null, FACE_UP: null, FACE_RIGHT: null, PLAYER: null, BERRY_TREE_GROWTH: null, TREE_DISGUISE: null, BURIED: null, INVISIBLE: null,
    WALK_IN_PLACE_DOWN: null, WALK_IN_PLACE_FAST_LEFT: null, JOG_IN_PLACE_UP: null, RAISE_HAND_AND_STOP: null, RUN_IN_PLACE_DOWN: null,
    WALK_SLOWLY_IN_PLACE_UP: null,
  };
  for (const [name, cls] of Object.entries(c)) assert.equal(classOf(name), cls, name);
});

test('parseMovementTypes reads the defines in file order and ignores the rest', () => {
  const text = '#ifndef X\n#define MOVEMENT_TYPE_NONE   0x0\n#define MOVEMENT_TYPE_WANDER_AROUND 0x2\n#define MOVEMENT_TYPE_BIG 16\n#define MOVEMENT_ACTION_X 0x3\n';
  assert.deepEqual(parseMovementTypes(text), [{ name: 'NONE', id: 0 }, { name: 'WANDER_AROUND', id: 2 }, { name: 'BIG', id: 16 }]);
  const g = groupTypes([{ name: 'NONE', id: 0 }, { name: 'LOOK_AROUND', id: 1 }, { name: 'WANDER_AROUND', id: 2 }]);
  assert.deepEqual(g.by.look, [1]);
  assert.deepEqual(g.by.wander, [2]);
  assert.deepEqual(g.statics, [0]);
});

test('renderLua and parseClasses round-trip; the copy class is not synced', () => {
  const types = [{ name: 'NONE', id: 0 }, { name: 'LOOK_AROUND', id: 1 }, { name: 'WANDER_AROUND', id: 2 }, { name: 'COPY_PLAYER', id: 0x35 },
    { name: 'WALK_UP_AND_DOWN', id: 0x19 }];
  const m = parseClasses(renderLua('-- h\n', types));
  assert.deepEqual([...m.entries()].sort((a, b) => a[0] - b[0]), [[1, 'look'], [2, 'wander'], [0x19, 'shuttle'], [0x35, 'copy']]);
  assert.ok(!SYNCED.includes('copy'));
  assert.deepEqual(SYNCED.filter((c) => !CLASSES.includes(c)), []);
});

test('the generated tables: Emerald numbering for BPEE (and BPES by fallback), FireRed adds 0x50 as a walker', () => {
  const e = parseClasses(dataFile('npc.lua'));
  assert.equal(e.get(0x01), 'look');
  assert.equal(e.get(0x0D), 'look');
  assert.equal(e.get(0x16), 'look');
  assert.equal(e.get(0x02), 'wander');
  assert.equal(e.get(0x06), 'wander');
  assert.equal(e.get(0x17), 'rotate');
  assert.equal(e.get(0x19), 'shuttle');
  assert.equal(e.get(0x1D), 'sequence');
  assert.equal(e.get(0x34), 'sequence');
  assert.equal(e.get(0x35), 'copy');
  assert.equal(e.get(0x3E), 'copy');
  assert.equal(e.get(0x39), undefined, 'the disguises are static');
  assert.equal(e.get(0x50), undefined, 'Emerald 0x50 is WALK_SLOWLY_IN_PLACE_RIGHT');
  assert.equal(e.size, 11 + 5 + 2 + 4 + 24 + 8);
  assert.deepEqual([...loadClasses(rec('bpes'))], [...e]);
  const f = parseClasses(dataFile('bpre/npc.lua'));
  assert.equal(f.get(0x50), 'wander', 'FireRed 0x50 is WANDER_AROUND_SLOWER');
  assert.equal(f.size, e.size + 1);
  for (const [k, v] of e) assert.equal(f.get(k), v, `0x${k.toString(16)} is the same in FireRed`);
});

// ---------------------------------------------------------------- a synthetic ROM: one map with five objects
function fakeGame() {
  const rom = Buffer.alloc(0x400);
  const at = (a) => a - GBA;
  const map = 0x100, objs = 0x110, script = 0x300, ball = 0x320;
  rom.writeUInt8(5, at(GBA + map));                 // object count
  rom.writeUInt32LE(GBA + objs, at(GBA + map + 4)); // object pointer
  const put = (i, lid, move, trainer, scr, flag) => {
    const a = objs + i * TEMPLATE_SIZE;
    rom.writeUInt8(lid, a + T.localId); rom.writeInt16LE(i + 1, a + T.x); rom.writeInt16LE(i + 2, a + T.y);
    rom.writeUInt8(move, a + T.move); rom.writeUInt16LE(trainer, a + T.trainer);
    rom.writeUInt32LE(scr ? GBA + scr : 0, a + T.script); rom.writeUInt16LE(flag, a + T.flag);
  };
  put(0, 1, 0x00, 0, script, 0);   // static
  put(1, 2, 0x02, 0, script, 7);   // wander, flag 7
  put(2, 3, 0x01, 1, script, 0);   // look trainer
  put(3, 4, 0x19, 0, script, 0);   // shuttle
  put(4, 5, 0x00, 0, ball, 9);     // item ball
  rom[script] = 0x02; // the plain script is a bare `end`; the ball runs setvar VAR_0x8004, 0x0D; callstd 1
  rom.set([0x16, 0x04, 0x80, 0x0D, 0x00, 0x09, 0x01, 0x02], ball);
  const g = {
    id: 'fake', rec: { title: 'fake' }, rom, data: { cmds: { 0x02: { name: 'end', len: 1 }, 0x09: { name: 'callstd', len: 2 }, 0x16: { name: 'setvar', len: 5 } } },
    policy: { flags: '0000000200', vars: '' },
    maps: [{ key: '0.0', name: 'Fake_Town', events: GBA + map }, { key: '0.1', name: 'Empty', events: 0 }],
    ...readers(rom),
  };
  return g;
}

test('readObjects and inventory on a synthetic ROM', () => {
  const g = fakeGame();
  const classes = new Map([[0x01, 'look'], [0x02, 'wander'], [0x19, 'shuttle']]);
  const objs = readObjects(g, classes);
  assert.equal(objs.length, 5);
  assert.deepEqual(objs.map((o) => o.cls), ['static', 'wander', 'look', 'shuttle', 'static']);
  assert.deepEqual(objs.map((o) => o.ball), [false, false, false, false, true]);
  assert.deepEqual(objs.map((o) => o.trainer), [false, false, true, false, false]);
  assert.equal(objs[1].policy, 2);
  assert.equal(objs[0].policy, -1);
  assert.equal(objs[3].x, 4);
  const inv = inventory(objs, 2);
  assert.equal(inv.total, 5);
  assert.equal(inv.maps, 2);
  assert.equal(inv.mapsWithObjects, 1);
  assert.equal(inv.balls, 1);
  assert.deepEqual([inv.classes.static.objects, inv.classes.look.objects, inv.classes.wander.objects, inv.classes.shuttle.objects], [1, 1, 1, 1]);
  assert.equal(inv.classes.look.trainers, 1);
  assert.deepEqual(inv.policy, { none: 3, 0: 0, 1: 0, 2: 1 });
  assert.deepEqual(inv.walkerPolicy, { none: 0, 0: 0, 1: 0, 2: 1 });
  assert.equal(inv.moverMaps.length, 1);
  assert.equal(inv.moverMaps[0].n, 2); // wander and shuttle; the look object only turns
  assert.equal(inv.hist['2'], 1);
});

test('isItemBall: only finditem (callstd 1); giveitem (callstd 0) and a plain script are not balls', () => {
  const g = fakeGame();
  assert.equal(isItemBall(g, GBA + 0x320), true);
  assert.equal(isItemBall(g, GBA + 0x300), false);
  g.rom[0x320 + 6] = 0x00; // callstd 0
  assert.equal(isItemBall(g, GBA + 0x320), false);
});

// ---------------------------------------------------------------- the real ROMs: the numbers of the design, section 2
const counts = (inv) => ({
  static: inv.classes.static.objects, look: inv.classes.look.objects, lookTrainers: inv.classes.look.trainers,
  wander: inv.classes.wander.objects, wanderTrainers: inv.classes.wander.trainers,
  rotate: inv.classes.rotate.objects, shuttle: inv.classes.shuttle.objects, sequence: inv.classes.sequence.objects,
  copy: inv.classes.copy.objects, balls: inv.balls, total: inv.total, maps: inv.maps, moverMaps: inv.moverMaps.length,
  hist: inv.hist, policy: inv.policy, walkerPolicy: inv.walkerPolicy,
});
const EMERALD = {
  static: 1929, look: 517, lookTrainers: 125, wander: 231, wanderTrainers: 0, rotate: 22, shuttle: 42, sequence: 31, copy: 7, balls: 162,
  total: 2941, maps: 518, moverMaps: 141, hist: { 1: 70, 2: 35, 3: 13, '4-5': 15, '6-10': 8, '11+': 0 },
  policy: { none: 1790, 0: 142, 1: 360, 2: 487 }, walkerPolicy: { none: 204, 0: 6, 1: 0, 2: 21 },
};
// The design counted FireRed's 0x50 as an Emerald in-place type (static 938, wander 184); it is WANDER_AROUND_SLOWER: one object
// (FuchsiaCity local id 2) moves from static to wander
const FIRERED = {
  static: 937, look: 318, lookTrainers: 96, wander: 185, wanderTrainers: 42, rotate: 1, shuttle: 17, sequence: 22, copy: 0, balls: 168,
  total: 1648, maps: 425, moverMaps: 134, hist: { 1: 81, 2: 41, 3: 2, '4-5': 6, '6-10': 4, '11+': 0 },
  policy: { none: 1043, 0: 187, 1: 0, 2: 250 }, walkerPolicy: { none: 158, 0: 0, 1: 0, 2: 27 },
};
for (const [id, want] of [['bpee', EMERALD], ['bpes', EMERALD], ['bpre', FIRERED], ['bpge', FIRERED]]) {
  const romPath = romOf(id);
  test(`${id}: the inventory reproduces the counts of the design (section 2)`, { skip: noStory || (romPath ? false : `no ${id} dump (set COOP_ROM or COOP_ROMS)`) }, () => {
    const g = loadGame(id, { romPath });
    const inv = inventory(readObjects(g, loadClasses(g.rec)), g.maps.length);
    assert.deepEqual(counts(inv), want);
    if (id !== 'bpre' && id !== 'bpge') assert.equal(inv.moverMaps[0].n, 10); // Battle Frontier Outside West
  });
}
