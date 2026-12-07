// SPDX-License-Identifier: GPL-3.0-or-later

// npc-sync-busy-maps: npc-sync-walkers's invariant on the busier maps of the inventory, for the
// design's long run: both players stand still for 1800 frames, then B walks around A for 1800 frames. The busy maps (Slateport City and
// Route 110 on Emerald, Viridian City on FireRed) start from saved states (harness/lib/boot.mjs BUSY_MAPS, per ROM PLACE.busy) next to
// the map's own walkers; everything else is the map's own.
// Per map: (1) B's copies of the walkers both games hold are taken over and A's keep their own types; (2) while both stand still,
// B's copy stands on A's tile or the one A's leaving (no mismatch over STREAK frames, 95% of the samples, lag within STREAK);
// (3) while B walks around, the same; (4) nothing was dropped by the stub, the replay used native steps.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { pos } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { BUSY_MAPS } from '../lib/boot.mjs';
import { objects, stats, driven, synced, box16, sample, invariant, STREAK } from './npc-sync-walkers.mjs';

export const title = 'NPC sync: the walkers of the busy maps stay in step for 1800 + 1800 frames (stand still, then B walks around)';

const LOOP = ['RIGHT', 'RIGHT', 'DOWN', 'DOWN', 'LEFT', 'LEFT', 'UP', 'UP'];

async function one(t, states, name) {
  const d = await Duo.start({ stateA: states[name], stateB: states[name] });
  try {
    await d.connect();
    await d.step(180);
    const where = await pos(d.A);
    const lids = await synced(d.A);
    const [oa, ob] = [await objects(d.A), await objects(d.B)];
    const held = lids.filter((l) => oa[l] && ob[l]);
    const dB = await driven(d.B);
    t.note(`${name}: ${where.group}:${where.map} (${where.x},${where.y}); synced objects ${lids.join(',')}; held by both: ${held.join(',')}`);
    t.check(`${name}: (1) at least two walkers are held by both games and B's copies are driven`, held.length >= 2 && held.every((l) => dB.includes(l)),
      `held ${held.join(',')}; driven in B ${dB.join(',')}`);
    const s0 = await stats(d.B);
    const still = await sample(d, 1800);
    const moved = held.filter((l) => new Set(still.map((s) => s.a[l] && `${s.a[l].x},${s.a[l].y}`)).size > 2);
    const i1 = invariant(still, held);
    t.check(`${name}: (2) 1800 frames standing: the copies stand on A's tile or the one A's leaving; no mismatch over ${STREAK} frames, 95% of the samples, lag within ${STREAK}`,
      i1.bad.length === 0 && i1.pct >= 95 && i1.lagMax <= STREAK && moved.length >= 1,
      `walkers that moved ${moved.join(',') || 'none'}; ${i1.pct}% match (${i1.exact}% same tile, lag at most ${i1.lagMax}), longest mismatch ${i1.streak} frames; ${i1.bad.slice(0, 4).join(' | ')}`);
    // B walks around for 1800 frames (a tile every 36 frames along a square, sampled throughout)
    let k = 0;
    const around = await sample(d, 1800, async (tt) => {
      if (tt % 36 === 0) { await d.B.keys(KEY[LOOP[k++ % LOOP.length]]); } // a 20-frame press, then 16 frames free: about one tile
      else if (tt % 36 === 20) await d.B.keys(0);
    });
    await d.B.keys(0);
    const i2 = invariant(around, held, { blockedByB: true });
    t.check(`${name}: (3) 1800 frames with B walking around: the same invariant`,
      i2.bad.length === 0 && i2.pct >= 95 && i2.lagMax <= STREAK,
      `${i2.pct}% match (${i2.exact}% same tile, lag at most ${i2.lagMax}), longest mismatch ${i2.streak} frames; ${i2.bad.slice(0, 4).join(' | ')}; held steps ${await box16(d.B, 'NPC_HELD')}`);
    const s1 = await stats(d.B), steps = s1.steps - s0.steps, places = s1.places - s0.places;
    const dropped = [await box16(d.A, 'NPC_DROPPED'), await box16(d.B, 'NPC_DROPPED')];
    t.check(`${name}: (4) replayed with native steps (placements at most a quarter of them), nothing dropped by the stub`,
      steps > 0 && places * 4 <= steps + 4 && dropped.every((n) => n === 0), `B steps ${steps}, places ${places}, faces ${s1.faces - s0.faces}; dropped A ${dropped[0]} B ${dropped[1]}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (!BUSY_MAPS.length) { t.note('no busy map on this game (PLACE.busy)'); return; }
  for (const { name } of BUSY_MAPS) await one(t, states, name);
}
