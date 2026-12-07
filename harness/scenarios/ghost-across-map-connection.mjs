// SPDX-License-Identifier: GPL-3.0-or-later

// ghost-across-map-connection: the partner's ghost stays drawn across a map connection.
// A and B stand in single file on a connected map edge (the place leash-map-connection finds), A on the edge row. A walks 2 tiles across the
// seam (the two now on either side of it), B follows across (both on the connected map), B walks back (on either side again,
// the other way round), A walks back (both home). Every frame (the Duo advancing one frame at a time) each game must hold its
// ghost of the other, on the other's tile as this game's grid lays the connected map (Geo:rel), at most GAP tiles behind; at
// the end of every leg exactly on it; and neither game removes, spawns or warps its ghost on the way (the engine shifts the
// object when the viewer crosses, the replay walks it across when the partner does).
// The helpers the ghost scenarios share (ghost-across-map-connection to ghost-catch-up-after-stall) live here. GHOST_ACROSS_MAP_CONNECTION_DEBUG=1 prints every frame.
import { NET_SLACK } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { posStr, holdFrames } from '../lib/game.mjs';
import { DIR, BACK, at, pick, onPlace, gather, install } from './leash-radius-stop.mjs';

export const title = 'OV2: the ghost stays drawn across a map connection, both ways, in both games';

// with a simulated network a message may be held NET_SLACK frames more: the ghost may be a tile further behind
export const GAP = NET_SLACK ? 2 : 1;

// each game's own place { group, map, x, y } (the save's position: it moves the frame a step starts)
export const where = async (e) => {
  const [g, m, x, y] = (await e.lua('local p = coop.client.save:position(); return p.group .. "," .. p.map .. "," .. p.x .. "," .. p.y')).split(',').map(Number);
  return { group: g, map: m, x, y };
};

// What e's game draws of the others, as offsets from e's own player: its live ghosts (local ids 0xF1 and 0xF2) from e's player
// object, and each other place given from e's place, through e's Geo:rel (null when the maps are not laid side by side). The
// object's tile and the save's place differ for a frame or two on a map connection (the engine moves the place first and shifts
// the objects later: lib/partner.lua map_shifting), and offsets from each are what the screen shows on every frame.
export async function view(e, others) {
  const qs = others.map((q) => `{ group = ${q.group}, map = ${q.map}, x = ${q.x}, y = ${q.y} }`).join(', ');
  const s = await e.lua(`local c = coop.client; local s = c.save; local p = s:position(); local me = s:object(s:player_object_id()); local out = {}
    for _, lid in ipairs({ 0xF1, 0xF2 }) do
      for _, id in ipairs(s:objects_with(lid)) do local o = s:object(id); if o and o.active then out[#out + 1] = (o.x - me.x) .. "," .. (o.y - me.y) end end
    end
    local ex = {}
    for _, q in ipairs({ ${qs} }) do local dx, dy = c.geo:rel(p, q); ex[#ex + 1] = dx and (dx .. "," .. dy) or "-" end
    return table.concat(out, " ") .. "|" .. table.concat(ex, " ")`);
  const [g, x] = s.split('|');
  const tile = (t) => { if (t === '-') return null; const [a, b] = t.split(',').map(Number); return { x: a, y: b }; };
  return { ghosts: g ? g.split(' ').map(tile) : [], want: x ? x.split(' ').map(tile) : [] };
}

const dist = (a, b) => Math.abs(a.x - b.x) + Math.abs(a.y - b.y);

// The best match of ghosts to wanted tiles (one ghost per partner): the largest distance of the best assignment, Infinity when a
// partner has no ghost (or is on no map laid beside this one)
export function worst(v) {
  if (v.want.some((w) => !w) || v.ghosts.length < v.want.length) return Infinity;
  if (v.want.length === 1) return Math.min(...v.ghosts.map((g) => dist(g, v.want[0])));
  const [a, b] = v.want;
  let best = Infinity;
  for (let i = 0; i < v.ghosts.length; i++) for (let j = 0; j < v.ghosts.length; j++) {
    if (i !== j) best = Math.min(best, Math.max(dist(v.ghosts[i], a), dist(v.ghosts[j], b)));
  }
  return best;
}

// one frame of every game of d: { [name]: { me, view, worst } }
export async function frame(d) {
  const places = await Promise.all(d.all.map(where));
  const out = {};
  await Promise.all(d.all.map(async (e, i) => {
    const v = await view(e, places.filter((_, j) => j !== i));
    out[e.name] = { me: places[i], view: v, worst: worst(v) };
  }));
  return out;
}

// e holds game dir g for `tiles` tiles, then lets go; `rest` more frames; every game sampled every frame. Returns the frames.
export async function leg(d, e, g, tiles, { rest = 40, keys = 0, debug = false } = {}) {
  await install(e);
  await e.lua('return coop.leash_bench.quiet()');
  const hold = holdFrames(tiles), out = [];
  await e.keys(KEY[DIR[g]] | keys);
  for (let i = 0; i < hold + rest; i++) {
    if (i === hold) await e.keys(0);
    await d.step(1);
    const f = await frame(d);
    out.push(f);
    if (debug) console.log(`    f${i} ${Object.entries(f).map(([n, x]) => `${n} ${x.me.map}:${x.me.x},${x.me.y} ghosts ${x.view.ghosts.map((t) => `${t.x},${t.y}`).join(' ') || '-'} want ${x.view.want.map((t) => (t ? `${t.x},${t.y}` : '-')).join(' ')} w${x.worst}`).join(' | ')}`);
  }
  await e.keys(0);
  return out;
}

// a leg's figures: frames with the players on different maps, frames some game lacked a ghost, the largest gap, the last frame's
export function sum(frames) {
  let apart = 0, lost = 0, gap = 0;
  for (const f of frames) {
    const xs = Object.values(f);
    if (xs.some((x) => x.me.group !== xs[0].me.group || x.me.map !== xs[0].me.map)) apart++;
    for (const x of xs) { if (x.worst === Infinity) lost++; else gap = Math.max(gap, x.worst); }
  }
  const end = Math.max(...Object.values(frames.at(-1)).map((x) => x.worst));
  return { apart, lost, gap, end };
}
export const fmt = (s) => `${s.apart} frames on different maps, ${s.lost} frames without a ghost, gap at most ${s.gap}, at the end ${s.end}`;

// each game's commands to its ghosts, counted by kind (lib/mailbox.lua CMD) from now on; slot writes too
export const countCmds = (e) => e.lua(`local c = coop.client; c._ov2 = {}; local box = c.box
  if not box._ov2_send then box._ov2_send = box.send; box._ov2_set = box.set_u8 end
  box.send = function(b, cmd) c._ov2[cmd.cmd] = (c._ov2[cmd.cmd] or 0) + 1; return b._ov2_send(b, cmd) end
  box.set_u8 = function(b, k, v) if v ~= 0 then c._ov2[k] = (c._ov2[k] or 0) + 1 end return b._ov2_set(b, k, v) end`);
export const cmds = async (e) => {
  const s = await e.lua(`local C = require("lib.mailbox").CMD; local n = coop.client._ov2 or {}
    return (n[C.SPAWN] or 0) .. "," .. (n[C.REMOVE] or 0) .. "," .. (n[C.WARP] or 0) .. "," .. (n.GQ1 or 0) .. "," .. (n.GQ2 or 0)`);
  const [spawn, remove, warp, gq1, gq2] = s.split(',').map(Number);
  return { spawn, remove, warp, gq1, gq2 };
};
export const cmdStr = (c) => `SPAWN ${c.spawn}, REMOVE ${c.remove}, WARP ${c.warp}, steps GQ1 ${c.gq1} GQ2 ${c.gq2}`;

// every game's ghosts exactly on their partners' tiles (at most max frames)
export async function settled(d, max = 300) {
  return d.until(async () => Object.values(await frame(d)).every((x) => x.worst === 0), { max });
}

// the tiles e walked from place p0 to where it stands now (through e's Geo:rel: p0 may be on a map laid beside e's). A held key
// may carry the player one tile further than holdFrames asked when the step crosses a connection (seen on FireRed's engine),
// so a leg back walks what the leg out really walked.
export async function walked(e, p0) {
  const s = await e.lua(`local dx, dy = coop.client.geo:rel(coop.client.save:position(), { group = ${p0.group}, map = ${p0.map}, x = ${p0.x}, y = ${p0.y} })
    return dx and tostring(math.abs(dx) + math.abs(dy)) or "-1"`);
  return Number(s);
}

export default async function (t, states) {
  const spot = await pick(states, 'edge');
  if (!t.check('a connected map edge with plain floor on both sides, on this ROM', spot, Object.keys(states).join(' '))) return;
  const { spot: e, state, warp, wild } = spot;
  const g = e.g;
  t.note(`${state}${warp ? ` -> warp ${warp.group}:${warp.map}` : ''}${wild ? ' (tall grass)' : ''}: edge (${e.x},${e.y}) going ${DIR[g]}`);
  const d = await onPlace(states, spot);
  try {
    await gather(d, [[d.A, e], [d.B, at(e, BACK[g], 1)]], { wild });
    t.check('each game draws its ghost on the other\'s tile before the walk', (await settled(d)) >= 0, JSON.stringify(await frame(d)));
    d.chunk = 1;
    for (const x of d.all) await countCmds(x);
    const debug = !!process.env.GHOST_ACROSS_MAP_CONNECTION_DEBUG;
    const legs = [
      ['A crosses the seam (B stays behind)', d.A, g],
      ['B crosses after it (both on the connected map)', d.B, g],
      ['B crosses back (on either side again)', d.B, BACK[g]],
      ['A crosses back (both home)', d.A, BACK[g]],
    ];
    const out = {}; // the tiles each player walked out, walked back the same
    for (const [what, who, dir] of legs) {
      const p0 = await where(who);
      const back = dir !== g;
      const s = sum(await leg(d, who, dir, back ? out[who.name] : 2, { debug }));
      const p1 = await where(who);
      if (!back) out[who.name] = Math.max(2, await walked(who, p0));
      const crossed = p0.group !== p1.group || p0.map !== p1.map;
      t.check(`${what}: ghosts drawn on every frame, at most ${GAP} tile behind, on the tile at the end`,
        crossed && s.lost === 0 && s.gap <= GAP && s.end === 0, `${who.name} ${posStr(p0)} -> ${posStr(p1)}; ${fmt(s)}`);
    }
    const c = { A: await cmds(d.A), B: await cmds(d.B) };
    t.check('no ghost removed, spawned again or warped on the way (the replay walks it, the engine shifts it)',
      c.A.spawn + c.A.remove + c.A.warp + c.B.spawn + c.B.remove + c.B.warp === 0, `A: ${cmdStr(c.A)}; B: ${cmdStr(c.B)}`);
  } finally { await d.close(); }
}
