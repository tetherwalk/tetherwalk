// SPDX-License-Identifier: GPL-3.0-or-later

// trick-house-rooms: the Trick House, puzzle rooms 2 to 8, two players. In each room one player reads the hidden scroll (a shared
// scene: it plays in both games), then each opens the door to the end room with the code, and each talks to the Trick Master and
// gets the prize of their own puzzle number (that number is each player's own, so the first player's prize moves nothing for the
// other). The puzzles themselves are not walked: the players are warped next to the scroll and to the door.
// Invented memory setup: the puzzle number, the room's trainers already beaten, and the warps.
// Run: node harness/run.mjs trick-house-rooms (Emerald only). COOP_ROOMS=2,5 picks rooms.
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Duo } from '../lib/duo.mjs';
import { KEY, ROOT } from '../lib/emu.mjs';
import { pos, posStr, setFlag, setVar, varGet, bagCount, inOverworld } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { FAMILY } from '../lib/addr.mjs';
import { free } from './joint-save.mjs';

export const title = 'Trick House rooms 2 to 8: the scroll is read together, the door and the prize are each player\'s own';
export const unlocked = true;
export const skip = () => (FAMILY === 'emerald' ? undefined : 'the Trick House is in Emerald');

// pret data/maps: the map group, the end room, room N = map N + 2; the scroll's tile in each room
const GROUP = 29, END = 1;
const SCROLL = { 2: [14, 14], 3: [0, 14], 4: [14, 13], 5: [11, 21], 6: [0, 10], 7: [6, 17], 8: [3, 21] };
// pret include/constants/vars.h, as indexes from 0x4000
const LEVEL = 0x44, puzzleState = (n) => 0xab + n - 1;
// pret data/maps/Route110_TrickHouseEnd: the item of puzzle n (Timer Ball, Hard Stone, Smoke Ball, TM12, Magnet, PP Max; the eighth
// prize is a tent for the PC, not a bag item)
const PRIZE = { 2: 10, 3: 204, 4: 194, 5: 300, 6: 208, 7: 71 };
// beside the scroll: the tile to stand on and the direction to face
const SIDES = [[0, 1, 'UP'], [0, -1, 'DOWN'], [-1, 0, 'RIGHT'], [1, 0, 'LEFT']];

const trainerFlags = (n) => [...readFileSync(join(ROOT, 'lua/data/onetime.lua'), 'utf8')
  .matchAll(new RegExp(`0x([0-9A-F]{4}), 1 \\}, -- Route110_TrickHousePuzzle${n}_`, 'g'))].map((m) => parseInt(m[1], 16));

export default async function (t, states) {
  const rooms = (process.env.COOP_ROOMS ?? '2,3,4,5,6,7,8').split(',').map(Number);
  for (const n of rooms) {
    try { await room(t, states, n); } catch (x) { t.check(`room ${n}: runs to its end`, false, x.message.split('\n')[0]); }
  }
}

async function room(t, states, n) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const press = async (e, key, hold = 4, after = 14) => { await e.keys(KEY[key]); await d.step(hold); await e.keys(0); await d.step(after); };
  // A on whoever is busy until both stay free; says whether B was ever busy
  const advance = async (max = 200) => {
    let partner = false;
    await d.step(60);
    for (let i = 0, calm = 0; i < max; i++) {
      const a = await free(d.A), b = await free(d.B);
      partner ||= !b;
      calm = a && b ? calm + 1 : 0;
      if (calm >= 4) return { done: true, partner };
      if (!a) await d.A.keys(KEY.A);
      if (!b) await d.B.keys(KEY.A);
      await d.step(4);
      await d.A.keys(0); await d.B.keys(0);
      await d.step(26);
    }
    return { done: false, partner };
  };
  const both = async (fn) => [await fn(d.A), await fn(d.B)];
  try {
    const flags = trainerFlags(n);
    for (const e of [d.A, d.B]) {
      await setVar(e, LEVEL, n - 1);
      for (const id of flags) await setFlag(e, id);
    }
    // the stub that runs the bench's warp is loaded by host / join, and the players are placed before them (as the story sweep does)
    for (const e of [d.A, d.B]) await e.lua('coop.client:install()');
    await d.step(30);
    const [sx, sy] = SCROLL[n];
    await teleport(d, d.A, GROUP, n + 2, sx, sy + 1);
    await teleport(d, d.B, GROUP, n + 2, sx + (sx > 0 ? -1 : 1), sy + 1);
    await d.connect();
    await d.step(240);
    await advance(); // whatever plays on arrival

    let partner = false, read = false;
    for (const [dx, dy, face] of SIDES) {
      if (sx + dx < 0 || sy + dy < 0) continue;
      await teleport(d, d.A, GROUP, n + 2, sx + dx, sy + dy);
      await press(d.A, face, 2, 16); // a short press turns without walking
      await press(d.A, 'A');
      const r = await advance();
      partner = r.partner;
      read = r.done && (await varGet(d.A, puzzleState(n))) >= 1;
      if (read) break;
    }
    const state = await both((e) => varGet(e, puzzleState(n)));
    t.check(`room ${n}: the scroll is read in both games, which end free with the same scroll variable`, read && partner && state[0] === state[1],
      `state ${state}; the scene ran in the partner's game: ${partner}`);
    if (!read) return;

    // the door: each player enters the code and walks into the end room
    for (const e of [d.A, d.B]) {
      await teleport(d, e, GROUP, n + 2, 13, 2);
      await press(e, 'UP', 2, 16);
      await press(e, 'A');
      await advance();
      for (let i = 0; i < 4 && (await pos(e)).map !== END; i++) await press(e, 'UP', 16, 60);
      await d.step(120);
    }
    const at = await both(pos);
    const there = at.every((p) => p.group === GROUP && p.map === END);
    t.check(`room ${n}: each opens the door and reaches the end room`, there, `A ${posStr(at[0])} B ${posStr(at[1])}`);
    if (!there) return;

    // the Trick Master, one player after the other
    const held = () => both((e) => bagCount(e, PRIZE[n]));
    const before = PRIZE[n] && await held();
    const talk = async (e, other) => {
      await teleport(d, other, GROUP, END, 6, 7);
      await teleport(d, e, GROUP, END, 5, 5);
      await press(e, 'LEFT', 2, 16);
      await press(e, 'A');
      const r = await advance(300);
      return r.done;
    };
    const doneA = await talk(d.A, d.B);
    const first = await both((e) => varGet(e, LEVEL));
    t.check(`room ${n}: the first player's prize moves only their own puzzle number`, doneA && first[0] === n && first[1] === n - 1, `numbers ${first}`);
    if (PRIZE[n]) {
      const mid = await held();
      t.check(`room ${n}: the first player's prize goes to their own bag only`, mid[0] === before[0] + 1 && mid[1] === before[1], `item ${PRIZE[n]}: ${before} -> ${mid}`);
    }
    const doneB = await talk(d.B, d.A);
    const second = await both((e) => varGet(e, LEVEL));
    t.check(`room ${n}: the second player gets theirs, both at the next puzzle`, doneB && second[0] === n && second[1] === n, `numbers ${second}`);
    if (PRIZE[n]) {
      const after = await held();
      t.check(`room ${n}: each bag gained its owner's prize, once`, after[0] === before[0] + 1 && after[1] === before[1] + 1, `item ${PRIZE[n]}: ${before} -> ${after}`);
    }
    t.check(`room ${n}: both games end in the overworld, free`, (await both(async (e) => (await inOverworld(e)) && (await free(e)))).every(Boolean));
  } finally { await d.close(); }
}
