// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of tools/story-pre.mjs on a synthetic ROM: no dump needed. Run: node --test tools/*.test.mjs
import realTest from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseStoryData, readers, GBA } from './story-lib.mjs';
import { solvePre, planRow } from './story-pre.mjs';

const here = dirname(fileURLToPath(import.meta.url));
// the generated storyscan data is not in the public export (a tool-only file): every test here skips there
const storyFile = join(here, '..', 'lua', 'data', 'storyscan.lua');
const haveStory = existsSync(storyFile);
const test = haveStory ? realTest : (name, a, b) => realTest(name, { skip: 'lua/data/storyscan.lua is not in this tree (generated data, not exported)' }, typeof a === 'function' ? a : b);
const data = haveStory ? parseStoryData(readFileSync(storyFile, 'utf8')) : { cmds: {} };
const op = (name) => Number(Object.entries(data.cmds).find(([, c]) => c.name === name)[0]);

// A tiny game: policy says flag 0x52 and var 0x4050 are shared
function game(bytes) {
  const rom = Buffer.alloc(0x200);
  Buffer.from(bytes).copy(rom, 0);
  const g = { rom, data, policy: { flags: '0'.repeat(0x52) + '1', vars: '0'.repeat(0x50) + '1' }, ...readers(rom) };
  return g;
}
const u16 = (v) => [v & 0xFF, v >> 8];
const u32 = (v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, v >>> 24];

test('solvePre finds the var value a branch needs and stops at the shared flag write', () => {
  // compare_var_to_value 0x4010, 3; goto_if EQ -> 0x20; end;   at 0x20: setflag 0x52; end
  const s = [op('compare_var_to_value'), ...u16(0x4010), ...u16(3), op('goto_if'), 1, ...u32(GBA + 0x20), op('end')];
  const bytes = new Array(0x20).fill(0).map((_, i) => s[i] ?? 0);
  bytes.push(op('setflag'), ...u16(0x52), op('end'));
  const r = solvePre(game(bytes), GBA);
  assert.ok(r, 'a path is found');
  assert.equal(r.vars.get(0x4010), 3);
  assert.equal(r.payload.kind, 'flag');
  assert.equal(r.payload.id, 0x52);
});

test('solvePre takes the free baseline branch and records it', () => {
  // checkflag 0x100; goto_if NE -> end-branch; setflag 0x52
  const bytes = [op('checkflag'), ...u16(0x100), op('goto_if'), 1, ...u32(GBA + 0x40), op('setflag'), ...u16(0x52), op('end')];
  const r = solvePre(game(bytes), GBA);
  assert.ok(r);
  assert.equal(r.flags.get(0x100), 0, 'the flag stays clear: the baseline branch costs nothing and is recorded');
  assert.ok(r.cost < 0.5, 'no flip was paid for');
});

test('solvePre gives up (null) on a script with no shared write', () => {
  const r = solvePre(game([op('end')]), GBA);
  assert.equal(r, null);
});

test('planRow falls back to the start constraints when no write is reachable', () => {
  const g = game([op('end')]);
  const p = planRow(g, { src: 'trigger', addr: GBA, var: 0x4050, val: 7, ot: null });
  assert.equal(p.how, 'start-only');
  assert.equal(p.vars[0x4050], 7);
});

test('solvePre reads checktrainerflag as that trainer flag and the battle sets its own trainer', () => {
  // trainerbattle <type with a post-battle script> trainer 7 -> post: checktrainerflag 7; goto_if FALSE -> end;
  // checktrainerflag 9; goto_if FALSE -> end; setflag 0x52 (the Route 109 Seashore House shape: all three beaten)
  const type = Number(Object.entries(data.tb).find(([, t]) => t.script >= 0)[0]), t = data.tb[type];
  const post = 0x60;
  const tb = [op('trainerbattle'), type, ...u16(7), ...u16(0)];
  for (let i = 0; i < t.n; i++) tb.push(...u32(i === t.script ? GBA + post : GBA + 0x100));
  tb.push(op('end'));
  const bytes = new Array(0x110).fill(0);
  tb.forEach((v, i) => { bytes[i] = v; });
  const body = [op('checktrainerflag'), ...u16(7), op('goto_if'), 0, ...u32(GBA + 0x100),
    op('checktrainerflag'), ...u16(9), op('goto_if'), 0, ...u32(GBA + 0x100), op('setflag'), ...u16(0x52), op('end')];
  body.forEach((v, i) => { bytes[post + i] = v; });
  bytes[0x100] = op('end');
  const g = { ...game(bytes), trainerFlagsStart: 0x500 };
  const r = solvePre(g, GBA);
  assert.ok(r, 'a path is found');
  assert.equal(r.flags.get(0x509), 1, 'the other trainer must be beaten before');
  assert.equal(r.flags.has(0x507), false, 'the row\'s own trainer is beaten by the battle, not by the pre-state');
});
