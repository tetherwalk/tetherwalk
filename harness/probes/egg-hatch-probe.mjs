// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { ensureStates } from '../lib/boot.mjs';
import { pos, PLAYER_PARTY, PLAYER_PARTY_COUNT, givePokemon } from '../lib/game.mjs';
import { REC, SPECIES } from '../lib/addr.mjs';

const STEPS = 780, CYCLES = 60;
const states = await ensureStates();
const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
let bad = 0;
const check = (name, ok, detail) => { if (!ok) bad++; console.log(`  ${ok ? 'PASS' : 'FAIL'}  ${name}  -> ${detail}`); };

// CFRU keeps the substructures in the clear in G, A, E, M order (personality 0): species/exp/friendship in G, the egg bit 30 of the IV word in M
async function giveEgg(e) {
  const mon = Buffer.alloc(100);
  mon.fill(0xff, 8, 18); mon[18] = 2; mon[19] = 2; mon.fill(0xff, 20, 27);
  const sec = Buffer.alloc(48);
  sec.writeUInt16LE(SPECIES.TREECKO, 0); sec.writeUInt32LE(135, 4); sec[9] = CYCLES;
  sec.writeUInt32LE((1 << 30) >>> 0, 36 + 4);
  let sum = 0;
  for (let i = 0; i < 48; i += 2) sum = (sum + sec.readUInt16LE(i)) & 0xffff;
  mon.writeUInt16LE(sum, 28); sec.copy(mon, 32);
  mon[84] = 5; mon.writeUInt16LE(20, 86); mon.writeUInt16LE(20, 88);
  if ((await e.r8(PLAYER_PARTY_COUNT)) === 0) await givePokemon(e); // slot 0 never empty (see the header)
  for (let i = 0; i < 100; i += 4) await e.w32(PLAYER_PARTY + 100 + i, mon.readUInt32LE(i));
  await e.w8(PLAYER_PARTY_COUNT, 2);
}
const cycles = (e) => e.r8(PLAYER_PARTY + 100 + 32 + 9);

// walks STEPS tiles one at a time on free ground (right, left, then up/down when blocked); returns the steps really taken
async function walkSteps(e, n) {
  let taken = 0, p = await pos(e), dir = 'RIGHT';
  const back = { RIGHT: 'LEFT', LEFT: 'RIGHT', UP: 'DOWN', DOWN: 'UP' };
  let blocked = 0;
  while (taken < n && blocked < 8) {
    const q = await d.walk(e, dir, 1);
    const moved = Math.abs(q.x - p.x) + Math.abs(q.y - p.y);
    if (moved === 0) { blocked++; dir = blocked % 2 ? back[dir] : (dir === 'RIGHT' || dir === 'LEFT' ? 'DOWN' : 'RIGHT'); } else { taken += moved; blocked = 0; if (taken % 3 === 0) dir = back[dir]; }
    p = q;
  }
  return taken;
}

try {
  await d.connect(); await d.step(60);
  const res = {};
  for (const pct of [100, 200]) {
    await d.A.lua(`coop.client:set_rule("egg_hatch", ${pct})`);
    await d.step(60);
    await giveEgg(d.A);
    await d.step(10);
    const c0 = await cycles(d.A);
    const taken = await walkSteps(d.A, STEPS);
    const c1 = await cycles(d.A);
    res[pct] = { c0, c1, taken, drop: c0 - c1 };
  }
  check(`${REC.id}: egg_hatch 100 %: the egg's cycles run down at the game's own pace`, res[100].c0 === CYCLES && res[100].drop >= 2, JSON.stringify(res[100]));
  check('egg_hatch 200 %: they run down twice as fast over the same walk', res[200].drop === 2 * res[100].drop && Math.abs(res[200].taken - res[100].taken) <= 3, JSON.stringify(res[200]));
} finally { await d.close(); }
process.exit(bad ? 1 : 0);
