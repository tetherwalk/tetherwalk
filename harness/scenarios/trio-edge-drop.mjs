// SPDX-License-Identifier: GPL-3.0-or-later

// trio-edge-drop: three hosts in one trio room in single file at a connected map edge (the place trio-two-ghosts-view uses:
// A on the edge row, B one tile behind, C two), and one player's network goes away for some 10 s while somebody crosses the
// seam, then comes back:
//   1  A crosses and A's own link is cut on the frame its map changes (one tile: a game whose own link is gone pauses itself
//      with "Not connected to your partner" until the partner is back, docs/guide.md, so it walks no further)
//   2  A crosses and B's link (one tile behind) is cut on that frame
//   3  B follows A across while A's link is cut
//   4  C, the last one, crosses (A and B already across) and C's link is cut on the frame its map changes
//   5  A crosses back during B's outage
// During the outage the two that stay draw each other once (with the first seat away they were drawn on both ghosts, on one tile).
// Pass = once the three are together again: all three agree on being synced; nobody is anywhere else than where they walked to
// (the mod has no rule that moves a player at a map connection with the default rules, so any move fails); each game draws both
// others, each on the tile its player really is on; everybody is free and really steps one tile when a key is pressed (and the
// ghosts follow those steps); each party is byte for byte what it was; no Lua error. Single sections: COOP_TED=1,...,5
// COOP_TED_DEBUG=1 prints every game's place and ghosts at each stage.
import { KEY } from '../lib/emu.mjs';
import { A as SYM, posStr, inOverworld } from '../lib/game.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { DIR, BACK, at, pick, onPlace, gather, once, install } from './leash-radius-stop.mjs';
import { frame, settled, where, walked } from './ghost-across-map-connection.mjs';
import { party, sameParty } from './trio-reserve-trainer-battle.mjs';

export const title = 'trio: a connection dies while somebody crosses a map edge: the three meet again, ghosts right, everybody free';

const OUTAGE = 600; // frames, some 10 s
const same = (p, q) => p.group === q.group && p.map === q.map && p.x === q.x && p.y === q.y;
const sameMap = (p, q) => p.group === q.group && p.map === q.map;
const synced = async (e) => (await e.lua('return tostring(coop.client:_synced())')) === 'true';
const all = async (es, f) => (await Promise.all(es.map(f))).every(Boolean);
const free = async (e) => (await inOverworld(e)) && (await e.r8(SYM.sLockFieldControls)) === 0 && (await e.r8(SYM.sGlobalScriptContextStatus)) === 2;
const places = async (d) => (await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await where(e))}`))).join('; ');
const picture = async (d) => Object.entries(await frame(d)).map(([n, x]) =>
  `${n} ${posStr(x.me)} ghosts ${x.view.ghosts.map((g) => `${g.x},${g.y}`).join(' ') || '-'} want ${x.view.want.map((w) => (w ? `${w.x},${w.y}` : '-')).join(' ')}`).join(' | ');
// both others drawn, no more, each on its tile
const drawn = async (d) => Object.values(await frame(d)).every((x) => x.view.ghosts.length === 2 && x.worst === 0);

// e holds dir g until it is n tiles from where it stood (through its game's Geo:rel: a step's start moves the save's place; on
// the frame of a crossing the place can change twice, so changes are not counted), frame by frame; onCross runs on the first
// frame the map is another. ok is false when the player stops short of n tiles; why says where and what held it
async function cross(d, e, g, n, onCross) {
  await install(e);
  await e.lua('return coop.leash_bench.quiet()');
  const chunk = d.chunk;
  d.chunk = 1;
  const p0 = await where(e);
  let k = 0, f = 0, told = false;
  await e.keys(KEY[DIR[g]]);
  for (; f < n * 16 + 90 && k !== n; f++) {
    await d.step(1);
    if (!told && !sameMap(p0, await where(e))) { told = true; onCross?.(); }
    k = await walked(e, p0);
  }
  await e.keys(0);
  await d.step(20);
  let end = await walked(e, p0);
  const ok = k === n && end === n;
  let why = `${f} frames, ${end} of ${n} tiles`;
  if (!ok) { // stopped short: what holds the player, and whether the same key pressed again moves it (then the walk is finished)
    why += `, at ${posStr(await where(e))}: lock ${await e.r8(SYM.sLockFieldControls)}, script ${await e.r8(SYM.sGlobalScriptContextStatus)}, ` +
      await e.lua('local c = coop.client; local o = {} for _, x in ipairs(c:_objects()) do o[#o + 1] = x.local_id .. "@" .. x.x .. "," .. x.y end return "keys_off " .. c.keys_off .. " leash_off " .. c.leash_off .. " people " .. table.concat(o, " ")');
    await d.step(40);
    await e.lua('return coop.leash_bench.quiet()');
    await e.keys(KEY[DIR[g]]);
    for (let i = 0; i < 90 && end < n; i++) { await d.step(1); end = await walked(e, p0); }
    await e.keys(0);
    await d.step(20);
    why += `; pressed again 60 frames later: ${await walked(e, p0)} of ${n}`;
  }
  d.chunk = chunk;
  return { ok, why };
}

// the ghost objects of each game by local id, with their tiles from the game's own player (debug)
const lids = async (d) => (await Promise.all(d.all.map(async (e) => `${e.name} ` + await e.lua(`local s = coop.client.save; local me = s:object(s:player_object_id()); local o = {}
  for _, lid in ipairs({ 0xF1, 0xF2 }) do for _, id in ipairs(s:objects_with(lid)) do local x = s:object(id)
    if x and x.active then o[#o + 1] = string.format("%X#%d@%d,%d", lid, id, x.x - me.x, x.y - me.y) end end end
  return table.concat(o, " ")`)))).join(' | ');

// one tile in some open direction: did e really move exactly one tile?
async function oneStep(d, e) {
  await install(e);
  const p0 = await where(e);
  const near = [];
  for (const o of d.all) { if (o === e) continue; const q = await where(o); if (sameMap(p0, q)) near.push(`${q.x},${q.y}`); }
  const g = await e.lua(`return coop.leash_bench.aside("", true, "${near.join(' ')}")`);
  if (g === '-') return { ok: false, why: `${e.name} at ${posStr(p0)}: no open tile beside it` };
  const r = await once(d, e, Number(g));
  const p1 = await where(e);
  const one = sameMap(p0, p1) && Math.abs(p1.x - p0.x) + Math.abs(p1.y - p0.y) === 1;
  return { ok: r.moved && one, why: `${e.name} ${DIR[g]} ${posStr(p0)} -> ${posStr(p1)}` };
}

// who crosses when (walks are [player, +1 forward / -1 back, tiles]): `before` with everybody connected; `cut` loses its network
// either on the frame `during`'s map changes (onCross) or before `during` starts
const CASES = {
  1: { what: 'A crosses, A\'s link cut on the frame its map changes', before: [], during: ['A', 1, 1], cut: 'A', onCross: true },
  2: { what: 'A crosses, B\'s link cut on that frame', before: [], during: ['A', 1, 2], cut: 'B', onCross: true },
  3: { what: 'B follows A across while A\'s link is cut', before: [['A', 1, 2]], during: ['B', 1, 2], cut: 'A', onCross: false },
  4: { what: 'C crosses last, C\'s link cut on the frame its map changes', before: [['A', 1, 3], ['B', 1, 3]], during: ['C', 1, 3], cut: 'C', onCross: true },
  5: { what: 'A crosses back during B\'s outage', before: [['A', 1, 2]], during: ['A', -1, 2], cut: 'B', onCross: false },
};

async function run(t, states, spot, n) {
  const c = CASES[n], e = spot.spot, g = e.g, debug = !!process.env.COOP_TED_DEBUG;
  const say = async (d, what) => { if (debug) console.log(`    (${n}) ${what}: ${await picture(d)}`); };
  const d = await onPlace(states, spot, { trio: true });
  try {
    await gather(d, [[d.A, e], [d.B, at(e, BACK[g], 1)], [d.C, at(e, BACK[g], 2)]], { wild: spot.wild });
    const from = d.all.map((x) => x.logs.length);
    const ready = (await settled(d)) >= 0 && (await drawn(d));
    t.check(`(${n}) ${c.what}: in single file, each game draws both others (precondition)`, ready, await picture(d));
    const own = await Promise.all(d.all.map(party));
    const walk = ([who, way, tiles], onCross) => cross(d, d[who], way > 0 ? g : BACK[g], tiles, onCross);
    for (const w of c.before) {
      const r = await walk(w);
      t.check(`(${n}) ${w[0]} crosses with everybody connected (precondition)`, r.ok && (await settled(d, 600)) >= 0, `${r.why}; ${await picture(d)}`);
    }
    await say(d, 'before the cut');
    const lost = d[c.cut], mover = d[c.during[0]];
    let cutAt = null;
    const cut = () => { d.net.down(lost); cutAt = mover.frame; };
    if (!c.onCross) { cut(); await d.step(30); }
    const start = await where(mover);
    const walked = await walk(c.during, c.onCross ? cut : undefined);
    const after = await where(mover);
    t.check(`(${n}) ${c.during[0]} walks ${c.during[2]} tiles across the seam with ${c.cut}'s network gone (precondition)`,
      walked.ok && cutAt !== null && !sameMap(start, after), `${posStr(start)} -> ${posStr(after)}; ${walked.why}; ${await places(d)}`);
    const want = await Promise.all(d.all.map(where)); // where each walked to
    await d.step(Math.max(0, OUTAGE - (mover.frame - cutAt)));
    await say(d, 'end of the outage');
    if (debug) console.log(`    (${n}) ghost objects in the outage: ${await lids(d)}`);
    const down = !(await synced(lost));
    t.check(`(${n}) ${c.cut}'s game is not synced during the outage, ${mover.frame - cutAt} frames (precondition)`, down, await picture(d));
    const seenNow = await frame(d);
    t.check(`(${n}) the two that stay draw each other once, and not ${c.cut}`, d.all.every((x) => x === lost || seenNow[x.name].view.ghosts.length === 1), await picture(d));
    d.net.up(lost);
    const back = await d.until(() => all(d.all, synced), { max: 4500 });
    t.check(`(${n}) the three agree on being synced again`, back >= 0, `in ${back} frames; ${(await Promise.all(d.all.map(async (x) => `${x.name} ${await synced(x)}`))).join(' ')}`);
    const seen = await d.until(() => drawn(d), { max: 900 });
    await d.step(120);
    await say(d, 'together again');
    const now = await Promise.all(d.all.map(where));
    t.check(`(${n}) nobody was moved from where they walked to`, now.every((p, i) => same(p, want[i])),
      d.all.map((x, i) => `${x.name} ${posStr(want[i])} -> ${posStr(now[i])}`).join('; '));
    t.check(`(${n}) each game draws both others, each on its player's tile`, seen >= 0 && (await drawn(d)), `after ${seen} frames; ${await picture(d)}`);
    t.check(`(${n}) everybody is free`, await all(d.all, free), (await Promise.all(d.all.map(async (x) => `${x.name} ${await free(x)}`))).join(' '));
    for (const x of d.all) {
      const s = await oneStep(d, x);
      t.check(`(${n}) ${x.name} steps one tile when its key is pressed`, s.ok, s.why);
    }
    t.check(`(${n}) after those steps each game draws both others on their tiles`, (await settled(d)) >= 0 && (await drawn(d)), await picture(d));
    const parties = await Promise.all(d.all.map(party));
    t.check(`(${n}) each party is as before`, parties.every((p, i) => sameParty(p, own[i])), parties.map((p, i) => `${d.all[i].name} ${sameParty(p, own[i])}`).join(' '));
    t.check(`(${n}) the three still agree on being synced`, await all(d.all, synced), '');
    const errs = d.all.flatMap((x, i) => luaErrors(x, from[i]));
    t.check(`(${n}) no Lua error`, errs.length === 0, errs[0] ?? '');
  } finally { await d.close(); }
}

export default async function (t, states) {
  const spot = await pick(states, 'edge');
  if (!t.check('a connected map edge with plain floor on both sides, on this ROM', spot, Object.keys(states).join(' '))) return;
  const e = spot.spot;
  t.note(`${spot.state}${spot.warp ? ` -> warp ${spot.warp.group}:${spot.warp.map}` : ''}${spot.wild ? ' (tall grass)' : ''}: edge (${e.x},${e.y}) going ${DIR[e.g]}`);
  const want = (n) => !process.env.COOP_TED || process.env.COOP_TED.split(',').includes(String(n));
  for (const n of Object.keys(CASES).map(Number)) if (want(n)) await run(t, states, spot, n);
}
