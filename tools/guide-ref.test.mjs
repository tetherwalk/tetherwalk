// SPDX-License-Identifier: GPL-3.0-or-later

// The route guide's script reader (tools/guide-ref.mjs) and the command tables derived for the Lua side (tools/gen-scriptops.mjs),
// on synthetic scripts: no ROM. The committed storyscan.lua supplies the command numbers.
import realTest from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseStoryData } from './story-lib.mjs';
import { walk, classify, mapShopsGifts } from './guide-ref.mjs';
import { render, targets } from './gen-scriptops.mjs';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
// the generated storyscan data is not in the public export (a tool-only file): every test here skips there
const storyFile = join(root, 'lua/data/storyscan.lua');
const haveStory = existsSync(storyFile);
const test = haveStory ? realTest : (name, a, b) => realTest(name, { skip: 'lua/data/storyscan.lua is not in this tree (generated data, not exported)' }, typeof a === 'function' ? a : b);
const data = haveStory ? parseStoryData(readFileSync(storyFile, 'utf8')) : { cmds: {} };
const op = {};
for (const [k, c] of Object.entries(data.cmds)) op[c.name] = Number(k);
const GBA = 0x08000000;

// A sparse byte store with a script builder; reads give 0 elsewhere
function mem() {
  const b = new Map();
  const put = (a, ...bytes) => { bytes.forEach((v, i) => b.set(a + i, v & 0xFF)); return a + bytes.length; };
  const u16 = (a, v) => put(a, v, v >> 8);
  const u32 = (a, v) => put(a, v, v >>> 8, v >>> 16, v >>> 24);
  const rd = { r8: async (a) => b.get(a) ?? 0, r16: async (a) => (b.get(a) ?? 0) | ((b.get(a + 1) ?? 0) << 8), r32: async (a) => ((b.get(a) ?? 0) | ((b.get(a + 1) ?? 0) << 8) | ((b.get(a + 2) ?? 0) << 16) | ((b.get(a + 3) ?? 0) << 24)) >>> 0 };
  return { rd, put, u16, u32 };
}

test('an item given once under its own flag is plain with that flag as the mark', async () => {
  const m = mem();
  const S = GBA + 0x1000;
  let a = m.put(S, op.checkflag); a = m.u16(a, 0x400);
  a = m.put(a, op.goto_if, 1); a = m.u32(a, S + 25);
  a = m.put(a, op.setvar); a = m.u16(a, 0x8000); a = m.u16(a, 17);
  a = m.put(a, op.setvar); a = m.u16(a, 0x8001); a = m.u16(a, 2);
  a = m.put(a, op.callstd, 0);
  a = m.put(a, op.setflag); a = m.u16(a, 0x400);
  a = m.put(a, op.end);
  m.put(a, op.end);
  const w = await walk(m.rd, data, S);
  assert.equal(w.gifts.length, 1);
  assert.equal(w.gifts[0].item, 17);
  assert.equal(w.gifts[0].qty, 2);
  const c = classify(w.gifts[0], w.setFlags);
  assert.deepEqual([c.may, c.guard], [false, 0x400]);
});

test('a Pokemon given only when a story var says so may be given, and a shop list is read to its end', async () => {
  const m = mem();
  const S = GBA + 0x2000, LIST = GBA + 0x3000;
  let a = m.put(S, op.compare_var_to_value); a = m.u16(a, 0x4050); a = m.u16(a, 1);
  a = m.put(a, op.goto_if, 1); a = m.u32(a, S + 12);
  a = m.put(a, op.end);
  a = m.put(a, op.givemon); a = m.u16(a, 261); a = m.put(a, 5); a = m.u16(a, 0);
  const T = GBA + 0x2800;
  let b = m.put(T, op.pokemart); b = m.u32(b, LIST);
  m.put(b, op.end);
  let l = m.u16(LIST, 13); l = m.u16(l, 4); m.u16(l, 0);
  const w = await walk(m.rd, data, S);
  assert.equal(w.gifts.length, 1);
  assert.equal(w.gifts[0].species, 261);
  assert.equal(w.gifts[0].level, 5);
  assert.equal(classify(w.gifts[0], w.setFlags).may, true);
  assert.deepEqual((await walk(m.rd, data, T)).marts.map((x) => x.list), [LIST]);
});

test('a loop in a script ends and the walk is bounded', async () => {
  const m = mem();
  const S = GBA + 0x4000;
  let a = m.put(S, op.goto); m.u32(a, S);
  const w = await walk(m.rd, data, S);
  assert.deepEqual([w.gifts.length, w.marts.length], [0, 0]);
  const header = GBA + 0x5000;
  m.u32(header + 4, 0); // no events
  assert.deepEqual(await mapShopsGifts(m.rd, data, header), { marts: [], decos: [], points: [], gifts: [] });
});

test('a gift whose item is a script var resolves where the script set it, and one free path proves it', async () => {
  const m = mem();
  const S = GBA + 0x6000, F = GBA + 0x6400;
  let a = m.put(S, op.setvar); a = m.u16(a, 0x8004); a = m.u16(a, 20);
  a = m.put(a, op.copyvar); a = m.u16(a, 0x8000); a = m.u16(a, 0x8004);
  a = m.put(a, op.setvar); a = m.u16(a, 0x8001); a = m.u16(a, 3);
  a = m.put(a, op.callstd, 0);
  m.put(a, op.end);
  let w = await walk(m.rd, data, S);
  assert.deepEqual(w.gifts.map((g) => [g.item, g.qty]), [[20, 3]]);
  assert.equal(classify(w.gifts[0], w.setFlags).may, false);
  // one give site reached under a story var on one path and with no condition on the other: proven (before: may give)
  const T = GBA + 0x6800, X = GBA + 0x6900, Y = GBA + 0x6A00;
  a = m.put(T, op.yesnobox, 20, 8);
  a = m.put(a, op.compare_var_to_value); a = m.u16(a, 0x800D); a = m.u16(a, 1);
  a = m.put(a, op.goto_if, 1); a = m.u32(a, Y);
  m.put(a, op.goto); m.u32(a + 1, X);
  a = m.put(Y, op.compare_var_to_value); a = m.u16(a, 0x4050); a = m.u16(a, 1);
  a = m.put(a, op.goto_if, 1); a = m.u32(a, X);
  m.put(a, op.end);
  a = m.put(X, op.additem); a = m.u16(a, 21); a = m.u16(a, 2); m.put(a, op.end);
  w = await walk(m.rd, data, T);
  assert.equal(w.gifts.length, 1);
  assert.ok(w.gifts[0].ctxs.length >= 2, 'two ways to the site');
  assert.equal(classify(w.gifts[0], w.setFlags).may, false, 'one way is free');
  // the same site only under the story var stays "may give"
  a = m.put(GBA + 0x6B00, op.compare_var_to_value); a = m.u16(a, 0x4050); a = m.u16(a, 1);
  a = m.put(a, op.goto_if, 1); a = m.u32(a, X);
  m.put(a, op.end);
  w = await walk(m.rd, data, GBA + 0x6B00);
  assert.equal(classify(w.gifts[0], w.setFlags).may, true);
});

test('a Battle Frontier point purchase is priced in points, and a decoration shop is its own list', async () => {
  const m = mem();
  const S = GBA + 0x7000, D = GBA + 0x7400, LIST = GBA + 0x7800;
  const bp = data.specials.indexOf('TakeFrontierBattlePoints');
  assert.ok(bp >= 0, 'the data name the special');
  let a = m.put(S, op.setvar); a = m.u16(a, 0x8008); a = m.u16(a, 25);
  a = m.put(a, op.setvar); a = m.u16(a, 0x8009); a = m.u16(a, 33);
  a = m.put(a, op.copyvar); a = m.u16(a, 0x8004); a = m.u16(a, 0x8008);
  a = m.put(a, op.special); a = m.u16(a, bp);
  a = m.put(a, op.additem); a = m.u16(a, 0x8009); a = m.u16(a, 1);
  m.put(a, op.end);
  const w = await walk(m.rd, data, S);
  assert.deepEqual(w.gifts.map((g) => [g.kind, g.item, g.bp]), [['item', 33, 25]]);
  if (op.pokemartdecoration) {
    a = m.put(D, op.pokemartdecoration); a = m.u32(a, LIST); m.put(a, op.end);
    a = m.u16(LIST, 5); a = m.u16(a, 7); m.u16(a, 0);
    assert.deepEqual((await walk(m.rd, data, D)).decos.map((x) => x.list), [LIST]);
  }
});

test('every scriptops.lua reproduces from its storyscan.lua and is complete', () => {
  const ts = targets();
  assert.ok(ts.length >= 13, `a scriptops.lua beside every storyscan.lua: ${ts.length}`);
  for (const t of ts) {
    const text = render(readFileSync(t.src, 'utf8'), `lua/data/${t.dir ? `${t.dir}/` : ''}storyscan.lua`);
    assert.equal(readFileSync(t.dst, 'utf8'), text, `${t.dst} is up to date`);
    for (const n of ['pokemart', 'givemon', 'giveegg', 'additem', 'callstd', 'goto_if', 'trainerbattle']) {
      // a build where givemon is a native with inline arguments (pokeemerald-expansion) lists it under natives instead
      const native = n === 'givemon' && /\n  natives = \{[^\n]*"givemon" \}/.test(text);
      assert.ok(text.includes(`["${n}"] =`) || native, `${t.dir || 'root'} has ${n}`);
    }
  }
});
