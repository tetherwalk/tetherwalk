// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { ensureStates } from '../lib/boot.mjs';
import { KEY } from '../lib/emu.mjs';
import { setFlag, clearFlag, flag, pos, posStr, inOverworld, givePokemon, setVar, varGet, A } from '../lib/game.mjs';
import { K, REC } from '../lib/addr.mjs';
import { teleport } from '../lib/story-case.mjs';

const F1 = [1, 39], F2 = [1, 40], ROUTE23 = [3, 42];
const VARS = [0x64, 0x65, 0x66, 0x67], HIDE_2F = 0x58, HIDE_3F = 0x59, USE_STRENGTH = 0x805, BOULDER_GFX = 97;
// From 2F (14,10), one letter a move: a step, a boulder push or a ladder
const WAY = 'SEESEEEESSSSSEEESSEEEEEEEEEEEEEEEEENNNNNWWWWWWNNNNNNNNNNNWWWWWWWWWWWWWWWWWWWWWWSWWWWWNWNWSSEEEEESSSWSWWWWWWSESSSSSSSESSWSSSSSSSSWSSSESEEEESEEES';
const DIR = { N: KEY.UP, S: KEY.DOWN, W: KEY.LEFT, E: KEY.RIGHT };
// One barrier tile of each floor, by map
const BARRIER = { 39: [[12, 14]], 40: [[13, 10], [33, 16]], 41: [[12, 12]] };

let bad = 0;
const check = (name, ok, detail) => { if (!ok) bad++; console.log(`  ${ok ? 'PASS' : 'FAIL'}  ${name}  -> ${detail}`); };
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sGlobalScriptContextStatus)) === 2 && (await e.r8(A.sLockFieldControls)) === 0;
const solidAt = (e, [x, y]) => e.lua(`local f = require("lib.follow"); local m = coop.client.env.mem
  local w, p = m.read32(f.BACKUP_LAYOUT), m.read32(f.BACKUP_LAYOUT + 8)
  return (m.read16(p + ((${y} + 7) * w + ${x} + 7) * 2) & 0x0C00) ~= 0 and "#" or "."`);
const barriers = async (e) => { let s = ''; for (const t of BARRIER[(await pos(e)).map] ?? []) s += await solidAt(e, t); return s; };
const vars = async (e) => { const v = []; for (const i of VARS) v.push(await varGet(e, i)); return v.join(','); };
const boulders = async (e) => {
  const b = await e.rr(A.gObjectEvents, 16 * 0x24), out = [];
  for (let o = 0; o < 16 * 0x24; o += 0x24) if ((b[o] & 1) && b[o + 5] === BOULDER_GFX) out.push([b.readInt16LE(o + 0x10) - 7, b.readInt16LE(o + 0x12) - 7]);
  return JSON.stringify(out);
};

const states = await ensureStates();
const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
const rr = REC.id === 'rr41';
try {
  await d.connect(); await d.step(120);
  for (const e of [d.A, d.B]) {
    await givePokemon(e, { species: 143, level: 100, exp: 1250000, hp: 999, stat: 999, moves: [[34, 15]] });
    await setVar(e, K.VAR_REPEL_STEP_COUNT - 0x4000, 250);
    for (const i of VARS) await setVar(e, i, 100);
    await clearFlag(e, HIDE_2F); await setFlag(e, HIDE_3F);
    // every trainer beaten: nobody stops the walk
    await e.lua(`local s = require("data.symbols"); local m = coop.client.env.mem
      local p = m.read32(s.addr.gSaveBlock1Ptr) + s.const.SB1_FLAGS + s.const.TRAINER_FLAGS_START // 8
      for i = 0, 95 do m.write8(p + i, 0xFF) end`);
  }
  await d.step(120);
  await teleport(d, d.B, ...F2, 14, 10);
  await teleport(d, d.A, ...F1, 11, 18);
  await d.step(120);
  const open = await barriers(d.B);
  check('before: B stands on 2F with both barriers open', open === '..', `barriers ${open}, B at ${posStr(await pos(d.B))}, vars ${await vars(d.B)}`);

  // A tries the cave's own door with B still inside: its arrival changes the story, so "Together" holds A there
  for (let i = 0; i < 8; i++) { await d.A.keys(KEY.DOWN); await d.step(8); await d.A.keys(0); await d.step(24); }
  await d.step(120);
  const held = await pos(d.A), said = d.A.logs.some((l) => !l.startsWith('@@') && /only goes on with your partner/.test(l));
  check('A is held at the cave\'s door while B is inside', held.group === F1[0] && held.map === F1[1] && said, `${posStr(held)}; told: ${said}`);
  // A leaves without a door, as an Escape Rope does (a script warp): Route 23's arrival script runs in A's game
  await teleport(d, d.A, ...ROUTE23, 5, 29);
  await d.step(600);
  const a = await pos(d.A);
  check('A is out on Route 23', a.group === ROUTE23[0] && a.map === ROUTE23[1], posStr(a));
  const got = await vars(d.B), flags = `${await flag(d.B, HIDE_2F)}${await flag(d.B, HIDE_3F)}`;
  check(rr ? 'B\'s switch vars stay (no reset in this game)' : 'B\'s switch vars are reset while B is inside', got === (rr ? '100,100,100,100' : '0,0,0,0'), `vars ${got}; hide flags 2F,3F ${flags}`);
  check('the boulder flags reach B', flags === '10', flags);
  const now = await barriers(d.B);
  check('the floor B stands on is not redrawn: barriers still open', now === '..', `barriers ${now}, ${await boulders(d.B)}`);

  // B changes floor and comes back: the load script draws what the story says now
  await teleport(d, d.B, ...F1, 3, 3);
  await teleport(d, d.B, ...F2, 14, 10);
  const re = await barriers(d.B);
  check(`after a reload B's 2F barriers are ${rr ? 'open' : 'shut'}`, re === (rr ? '..' : '##'), re);
  if (!rr) {
    let at = 0, why = '';
    const floors = [];
    const seen = async () => `${posStr(await pos(d.B))} ${await boulders(d.B)}`;
    for (; at < WAY.length && !why; at++) {
      const was = await pos(d.B);
      if (was.group === ROUTE23[0]) break;
      await setFlag(d.B, USE_STRENGTH);
      const before = await seen();
      for (let i = 0; i < 24 && (await seen()) === before; i++) { await d.B.keys(DIR[WAY[at]]); await d.step(2); }
      await d.B.keys(0); await d.step(40);
      for (let i = 0; i < 60 && !(await free(d.B)); i++) await d.step(10);
      if ((await seen()) === before) why = `move ${at} (${WAY[at]}) does nothing at ${before}`;
      const p = await pos(d.B);
      if (p.map !== was.map || p.group !== was.group) { await d.step(60); floors.push(`${posStr(p)} barriers ${await barriers(d.B) || '-'}`); }
    }
    const end = await pos(d.B);
    check('B walks out of the cave with every barrier shut, pushing boulders only', end.group === ROUTE23[0] && end.map === ROUTE23[1], `${posStr(end)} after ${at} of ${WAY.length} moves ${why}; floors: ${floors.join('; ')}`);
    const last = await vars(d.B);
    check('no switch was pressed on the way', last === '0,0,0,0', last);
  }
} finally { await d.close(); }
process.exit(bad ? 1 : 0);
