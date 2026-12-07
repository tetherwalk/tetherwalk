// SPDX-License-Identifier: GPL-3.0-or-later

// npc-sync-walkers: the walkers of Littleroot Town in both games. A hosts: its game runs the walkers as
// the original does; B's copies stop deciding for themselves and replay A's steps (lib/npcs.lua, the stub's NPC ring).
// (1) B's copies of the self-moving objects are taken over (a FACE movement type) and A's keep their own types;
// (2) over 20 seconds of wandering, the design's invariant: at every sample B's copy stands on A's
// tile or on the tile A's is leaving; no mismatch lasts longer than STREAK frames (40 at 0 ms: a walking step, the batching and
// the next step queued behind it; NET_SLACK more with a simulated network) and at least 95% of the samples match; the walkers
// did walk; and B's copy is never more than STREAK frames behind (it stands on a tile A's left at most that long ago);
// (3) B's copies moved with native steps, few placements; nothing was dropped by the stub;
// (4) B walks around: steps that would enter B's tile are held, and once B moved on the copies catch up again;
// (5) B leaves the room: its copies get their own movement types back.
// No invented setup: the walkers are the map's own.
export const unlocked = true;
import { Duo, NET_SLACK } from '../lib/duo.mjs';
import { A, pos } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';

export const title = 'NPC sync: the walkers of a map stand on the same tiles in both games (host-driven, the guest replays)';

export const STREAK = 40 + NET_SLACK;
export const SAMPLE = 4;

// lid -> { x, y, d, type } of the map's own objects in `e` (not the player, not the partner's ghost)
export async function objects(e) {
  const p = await pos(e);
  const b = await e.rr(A.gObjectEvents, 16 * 0x24), out = {};
  for (let i = 0; i < 16; i++) {
    const o = b.subarray(i * 0x24, (i + 1) * 0x24), lid = o[8];
    if (!(o[0] & 1) || lid === 0xFF || lid === 0xF1 || o[9] !== p.map || o[10] !== p.group) continue;
    out[lid] = { x: o.readInt16LE(0x10) - 7, y: o.readInt16LE(0x12) - 7, px: o.readInt16LE(0x14) - 7, py: o.readInt16LE(0x16) - 7,
      d: o[0x18] & 0xF, type: o[6] };
  }
  return out;
}
export const stats = async (e) => JSON.parse(await e.lua('local s = coop.client.npcs.stats; return string.format(\'{"nm":%d,"ns":%d,"steps":%d,"places":%d,"faces":%d,"types":%d}\', s.nm, s.ns, s.steps, s.places, s.faces, s.types)'));
export const driven = async (e) => (await e.lua('local t = {} for lid, v in pairs(coop.client.npcs.driven) do if v then t[#t + 1] = lid end end table.sort(t) return table.concat(t, ",")')).split(',').filter(Boolean).map(Number);
export const synced = async (e) => (await e.lua('local t = {} for lid, v in pairs(coop.client.npcs.tpl) do if v.synced then t[#t + 1] = lid end end table.sort(t) return table.concat(t, ",")')).split(',').filter(Boolean).map(Number);
export const box16 = (e, name) => e.lua(`return tostring(coop.client.box:u16("${name}"))`).then(Number);

// Samples both games for `frames` frames; returns the samples [{ t, a, b }]
export async function sample(d, frames, during) {
  const out = [];
  for (let t = 0; t < frames; t += SAMPLE) {
    if (during) await during(t);
    out.push({ t, a: await objects(d.A), b: await objects(d.B), pb: await pos(d.B) });
    await d.step(SAMPLE);
  }
  return out;
}

// The invariant over the samples, per object A drives: B's copy on A's tile or A's previous tile. Returns { streak (the longest
// mismatch, frames), pct (matching samples), bad (the streaks over STREAK) }.
// blockedByB: a sample where B's own player stands on the tile A's walker is on counts as a match, and a copy next to B's player is not
// measured for lag (the design holds a step that would enter B's tile, as the game's own collision does: a copy cannot follow while B
// stands in its way). npc-sync-busy-maps turns it on for B's walk.
export function invariant(samples, lids, { blockedByB = false } = {}) {
  let n = 0, ok = 0, exact = 0, streak = 0, lagMax = 0;
  const bad = [];
  for (const lid of lids) {
    let run = 0;
    for (const { t, a, b, pb } of samples) {
      if (!a[lid] || !b[lid]) { run = 0; continue; }
      n++;
      const same = b[lid].x === a[lid].x && b[lid].y === a[lid].y;
      const blocked = blockedByB && pb && pb.x === a[lid].x && pb.y === a[lid].y;
      const match = same || blocked || (b[lid].x === a[lid].px && b[lid].y === a[lid].py);
      if (same) exact++;
      if (match) { ok++; run = 0; continue; }
      run += SAMPLE;
      streak = Math.max(streak, run);
      if (run > STREAK) bad.push(`t=${t} lid ${lid}: B (${b[lid].x},${b[lid].y}) A (${a[lid].x},${a[lid].y}) for ${run} frames`);
    }
  }
  // the lag: frames since A's object last stood on the tile B's copy stands on (the copy one step behind counts from there)
  for (const lid of lids) {
    for (let i = 0; i < samples.length; i++) {
      const b = samples[i].b[lid];
      if (!b || !samples[i].a[lid]) continue;
      const { pb } = samples[i];
      if (blockedByB && pb && Math.abs(pb.x - b.x) <= 1 && Math.abs(pb.y - b.y) <= 1) continue; // next to B's own player: its step may be held by B's tile, not a lag
      for (let j = i; j >= 0; j--) {
        const a = samples[j].a[lid];
        if (a && a.x === b.x && a.y === b.y) { lagMax = Math.max(lagMax, samples[i].t - samples[j].t); break; }
        // the copy did not exist before sample j+1: the game's own culling removed it while B's camera moved away and it came
        // back at the map's start tile (LeafGreen rev 1, Viridian). The lag is counted from its return; the mismatch check above
        // still demands that the stub puts it right within STREAK frames.
        if (!samples[j].b[lid]) { lagMax = Math.max(lagMax, samples[i].t - samples[j + 1].t); break; }
      }
    }
  }
  const pc = (k) => (n ? Math.round(1000 * k / n) / 10 : 0);
  return { streak, pct: pc(ok), exact: pc(exact), lagMax, bad };
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await d.step(120);
    // a game whose town walkers do not both load at the start tile walks both players to a spot that holds them (PLACE.walkers, rr41)
    if (PLACE.walkers) { for (const [dir, n] of PLACE.walkers) { await d.walk(d.A, dir, n); await d.walk(d.B, dir, n); } await d.step(120); }
    const lids = await synced(d.A);
    const objsA = await objects(d.A), objsB = await objects(d.B);
    const held = lids.filter((l) => objsA[l] && objsB[l]);
    t.note(`synced objects of the map: ${lids.join(', ')}; held by both: ${held.join(', ')}`);
    const dB = await driven(d.B);
    const FACE = (await d.A.lua('local K = require("data.symbols").const return K.MT_FACE_DOWN .. "," .. K.MT_FACE_UP .. "," .. K.MT_FACE_LEFT .. "," .. K.MT_FACE_RIGHT')).split(',').map(Number);
    const types = held.map((l) => `${l}: A 0x${objsA[l].type.toString(16)} B 0x${objsB[l].type.toString(16)}`).join('; ');
    t.check('(1) B\'s copies are taken over with FACE types, A\'s keep their own', held.length >= 2
      && held.every((l) => dB.includes(l) && FACE.includes(objsB[l].type) && !FACE.includes(objsA[l].type)),
      `driven in B: ${dB.join(',')}; ${types}`);

    const s0 = await stats(d.B);
    const samples = await sample(d, 1200);
    const moved = held.filter((l) => new Set(samples.map((s) => s.a[l] && `${s.a[l].x},${s.a[l].y}`)).size > 2);
    const inv = invariant(samples, held);
    t.check(`(2) for 20 s B's copies stand on A's tile or the one A's is leaving: no mismatch over ${STREAK} frames, 95% of the samples, never more than ${STREAK} frames behind; the walkers walked`,
      inv.bad.length === 0 && inv.pct >= 95 && inv.lagMax <= STREAK && moved.length >= 1,
      `walkers that moved: ${moved.join(',') || 'none'}; ${inv.pct}% match (${inv.exact}% on the same tile, lag at most ${inv.lagMax} frames), longest mismatch ${inv.streak} frames; ${inv.bad.slice(0, 4).join(' | ')}`);
    const s1 = await stats(d.B), sA = await stats(d.A);
    const steps = s1.steps - s0.steps, places = s1.places - s0.places;
    const dropped = [await box16(d.A, 'NPC_DROPPED'), await box16(d.B, 'NPC_DROPPED')];
    t.check('(3) replayed with native steps (placements at most a quarter of them), nothing dropped by the stub',
      steps > 0 && places * 4 <= steps + 4 && dropped.every((n) => n === 0),
      `B steps ${steps}, places ${places}, faces ${s1.faces - s0.faces}; A sent nm ${sA.nm}, ns ${sA.ns}; dropped A ${dropped[0]} B ${dropped[1]}`);

    // (4) B walks around for a while (its player may stand in a copy's way), then stands still
    const heldBefore = await box16(d.B, 'NPC_HELD');
    for (const dir of ['RIGHT', 'RIGHT', 'DOWN', 'DOWN', 'RIGHT', 'UP', 'LEFT', 'LEFT', 'UP']) await d.walk(d.B, dir, 1);
    const after = await sample(d, 600);
    const inv2 = invariant(after.slice(Math.ceil((STREAK + 60) / SAMPLE)), held);
    t.check('(4) after B walked around, the invariant holds again', inv2.bad.length === 0 && inv2.pct >= 95 && inv2.lagMax <= STREAK,
      `${inv2.pct}% match (${inv2.exact}% on the same tile, lag at most ${inv2.lagMax} frames), longest mismatch ${inv2.streak} frames; ${inv2.bad.slice(0, 4).join(' | ')}; held steps ${(await box16(d.B, 'NPC_HELD')) - heldBefore}`);

    // (5) B leaves: its copies get their own types back
    await d.B.lua('coop.leave()');
    await d.step(60);
    const objsB2 = await objects(d.B);
    const there = held.filter((l) => objsB2[l]);
    const back = there.filter((l) => objsB2[l].type === objsA[l].type);
    t.check('(5) B left the room: every copy has its own movement type back', there.length > 0 && back.length === there.length,
      there.map((l) => `${l}: 0x${objsB2[l].type.toString(16)}`).join('; '));
  } finally { await d.close(); }
}
