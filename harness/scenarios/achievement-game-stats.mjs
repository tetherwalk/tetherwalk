// SPDX-License-Identifier: GPL-3.0-or-later

// achievement-game-stats: the CFRU game-stat layout lib/achieve.lua assumes (pret's ids: steps 5, battles 7,
// captures 11, evolutions 14, Poke Center 15) holds on Radical Red 4.1. From the boot's home town state the player walks
// a counted number of steps and the whole stat array (SaveBlock1 + SB1_GAME_STATS, each word XOR the SaveBlock2 key: the data's constants)
// is read before and after: exactly one stat grows, by exactly the steps taken, and it is the one the module names as STEPS.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<the hack's patch> COOP_BENCH_UNLOCK=<rr41> COOP_LOCAL=.local-<id> node harness/run.mjs achievement-game-stats
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Emu, ROOT } from '../lib/emu.mjs';
import { REC, A, K } from '../lib/addr.mjs';
import { pos, walk, inOverworld } from '../lib/game.mjs';

export const title = 'CFRU hacks: the steps game stat grows by exactly one per step and is the id lib/achieve.lua reads';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Radical Red 4.1 only (COOP_BENCH_UNLOCK); the active ROM is ${REC.id}`;
  return undefined;
}

const NUM_GAME_STATS = 50; // pret game_stat.h
const say = (m) => console.log(`  [achievement-game-stats] ${m}`);

async function stats(e) {
  const sb1 = await e.r32(A.gSaveBlock1Ptr), key = await e.r32((await e.r32(A.gSaveBlock2Ptr)) + K.SB2_KEY);
  const raw = await e.rr(sb1 + K.SB1_GAME_STATS, NUM_GAME_STATS * 4);
  return Array.from({ length: NUM_GAME_STATS }, (_, i) => (raw.readUInt32LE(i * 4) ^ key) >>> 0);
}

export default async function (t, states) {
  const src = readFileSync(join(ROOT, 'lua', 'lib', 'achieve.lua'), 'utf8');
  const STEPS = Number(/STAT = \{ STEPS = (\d+)/.exec(src)[1]);
  const e = await Emu.start({ name: 'achievement-game-stats' });
  try {
    await e.load(states.littleroot);
    await e.frames(60);
    t.check('the home town state is in the overworld', await inOverworld(e));
    const before = await stats(e);
    let p = await pos(e), moved = 0;
    const legs = [['RIGHT', 2], ['LEFT', 2], ['DOWN', 1], ['UP', 1], ['RIGHT', 3], ['LEFT', 3]];
    for (const [dir, n] of legs) {
      const q = await walk(e, dir, n);
      moved += Math.abs(q.x - p.x) + Math.abs(q.y - p.y);
      p = q;
    }
    await e.frames(30);
    const after = await stats(e);
    const grew = after.map((v, i) => [i, v - before[i]]).filter(([, d]) => d !== 0);
    say(`${REC.id}: walked ${moved} steps; stats that changed: ${grew.map(([i, d]) => `#${i} +${d}`).join(', ') || 'none'}`);
    t.check('the player really walked (at least 8 tiles of the counted legs)', moved >= 8, `moved ${moved}`);
    const hit = grew.filter(([, d]) => d === moved);
    t.check('exactly one game stat grew by exactly the steps taken', hit.length === 1, `${hit.length} stats grew by ${moved}`);
    t.check(`that stat is id ${STEPS}, the one lib/achieve.lua reads as STEPS`, hit.length === 1 && hit[0][0] === STEPS, `stat #${hit[0]?.[0]}`);
    t.check('no other stat moved while walking', grew.length === 1, grew.map(([i, d]) => `#${i} +${d}`).join(', '));
  } finally { await e.close(); }
}
