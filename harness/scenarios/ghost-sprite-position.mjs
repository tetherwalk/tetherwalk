// SPDX-License-Identifier: GPL-3.0-or-later

// ghost-sprite-position: where the partner's sprite is drawn, against the player's tile, the partner's real tile and the map.
// Player 2 must not be drawn off the map or on Player 1's tile. lib/drawn.mjs records, every frame of each game's client on
// which both players are on one map: this player's tile, the partner's real tile, the tile of the partner's sprite, the map's own size
// and whether the sprite's tile is walkable. Pass: no case of the sprite at rest on this player's tile while a tile beside it is free (a
// place with no free neighbour is listed, not failed), none outside the map's own bounds, none on a tile that is not walkable, no jump
// of the drawn tile while nothing else changed. Five situations, each at 0 ms and at 80/30:
//   (1) a state load with both players on one tile, then one walks away and back onto the other's real tile;
//   (2) a connection between two outdoor maps, both players walking through it;
//   (3) door warps into the smallest indoor maps of the game: both warp to the same door tile (the warp leaves both on one tile);
//   (4) the same warp, then each walks one step (the sprite goes back to the real tile when they separate).
// The shared scenes are shared-scene-ghost-behind's (truck, house, scripted walks) and the story sweep's (COOP_DRAWN=<file> adds the recorder to every case);
// the intro's room is frlg-intro-lockstep's and frlg-intro-siblings-mixed's. COOP_GHOST_SPRITE_POSITION_REPORT=1 prints every case line (the evidence of the notes).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr } from '../lib/game.mjs';
import { REC, PLACE } from '../lib/addr.mjs';
import { NETS, teleport } from '../lib/story-case.mjs';
import { drawnLua, drawnStats, drawnCheck, drawnStr } from '../lib/drawn.mjs';
import { loadGame } from '../../tools/story-lib.mjs';
import { mapRoots } from '../../tools/story-lib.mjs';

export const title = 'the partner\'s sprite is never drawn on the player\'s tile, off the map or on a wall (a state load, a connection, door warps into small maps)';

const REPORT = process.env.COOP_GHOST_SPRITE_POSITION_REPORT === '1';
const MAPS = Number(process.env.COOP_GHOST_SPRITE_POSITION_MAPS ?? 6);
const netName = (k) => (k === '0' ? '0 ms' : '80/30');

async function report(t, tag, d) {
  const out = [];
  for (const e of [d.A, d.B]) {
    const s = await drawnStats(e);
    out.push([e, s]);
    if (REPORT) { t.note(`${tag}: ${e.name} ${drawnStr(s)} maps ${s.maps}`); for (const l of s.lines) t.note(`   ${l}`); }
  }
  return out;
}

async function install(d) { await d.A.lua(drawnLua); await d.B.lua(drawnLua); }

// (1) and (2)
async function loadAndWalk(t, states, netKey) {
  const tag = `(1) state load, @${netName(netKey)}`;
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, net: NETS[netKey], apart: true });
  try {
    await d.connect();
    await install(d);
    await d.step(300);
    // COOP_SHOTS=<dir> (the preview, never committed): both games right after the load, both players on one tile
    if (process.env.COOP_SHOTS && netKey === '0') for (const e of [d.A, d.B]) await e.shot(`${process.env.COOP_SHOTS}/case-state-load-${process.env.COOP_SHOTS_NAME ?? 'after'}-${e.name}.png`);
    const p0 = await pos(d.A);
    // one walks away and back onto the other's real tile: the sprite goes to the real tile and then beside again
    await d.walk(d.A, 'DOWN', 2); await d.step(120);
    await d.walk(d.A, 'UP', 2); await d.step(240);
    const p1 = await pos(d.A);
    t.note(`${tag}: A from ${posStr(p0)} to ${posStr(p1)} (back on the start tile: ${p0 && p1 && p0.x === p1.x && p0.y === p1.y})`);
    for (const [e, s] of await report(t, tag, d)) drawnCheck(t, tag, e.name, s);
  } finally { await d.close(); }
}

async function connection(t, states, netKey) {
  const tag = `(2) a connection between two outdoor maps, @${netName(netKey)}`;
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, net: NETS[netKey], apart: true });
  try {
    await d.connect();
    await install(d);
    await d.step(120);
    const start = await pos(d.A);
    // a column of the start map whose north edge is a connection (struct MapConnections at header+0xC: count, pointer to
    // {direction u8, offset s32, group u8, map u8}; direction 2 is north; the connection spans the neighbour's width shifted by offset).
    // A start map with no connection to the north uses its south edge
    // (direction 1): the start row is the map's last but one and the walk goes DOWN, then back UP
    const g = loadGame(REC.id);
    const me = g.maps.find((m) => m.g === start.group && m.m === start.map);
    let col = null;
    const conns = g.r32(me.header + 0xC);
    const w = g.r32(g.r32(me.header)), h = g.r32(g.r32(me.header) + 4);
    const edge = (dir) => {
      const out = [];
      if (!conns || !g.ok(conns)) return out;
      const n = g.r32(conns), arr = g.r32(conns + 4);
      for (let i = 0; i < n; i++) {
        const c = arr + i * 12;
        if (g.r8(c) !== dir) continue;
        const off = g.r32(c + 4) | 0, nb = g.maps.find((m) => m.g === g.r8(c + 8) && m.m === g.r8(c + 9));
        const nw = g.r32(g.r32(nb.header));
        const lo = Math.max(0, off), hi = Math.min(w, off + nw) - 1;
        for (let x = lo; x <= hi; x++) out.push(x);
      }
      return out;
    };
    let cols = edge(2), y0 = 1, away = 'UP', back = 'DOWN';
    if (cols.length === 0) { cols = edge(1); y0 = h - 2; away = 'DOWN'; back = 'UP'; }
    // the connection's columns that a player can walk through (a tree or a wall at the edge blocks some): the first that does
    cols.sort((a, b) => Math.abs(a - cols[cols.length >> 1]) - Math.abs(b - cols[cols.length >> 1]));
    for (const x of cols) {
      await teleport(d, d.A, start.group, start.map, x, y0);
      await d.walk(d.A, away, 3);
      const q = await pos(d.A);
      if (q.group !== start.group || q.map !== start.map) { col = x; break; }
    }
    t.check(`${tag}: a connection was found on the start map`, col !== null, `column ${col}, ${away === 'UP' ? 'north' : 'south'} edge`);
    const crossed = [];
    if (col !== null) {
      // both stand on one tile of the start map, then walk through the connection and a few tiles beyond it
      await teleport(d, d.A, start.group, start.map, col, y0);
      await teleport(d, d.B, start.group, start.map, col, y0);
      await d.step(120);
      for (const e of [d.A, d.B]) {
        for (let i = 0; i < 8; i++) await d.walk(e, away, 1);
        crossed.push(await pos(e));
      }
      // and back, across the connection again
      for (const e of [d.A, d.B]) for (let i = 0; i < 8; i++) await d.walk(e, back, 1);
      crossed.push(await pos(d.A), await pos(d.B));
    }
    await d.step(300);
    t.note(`${tag}: from ${posStr(start)} to ${crossed.map(posStr).join(' / ')}`);
    for (const [e, s] of await report(t, tag, d)) drawnCheck(t, tag, e.name, s);
  } finally { await d.close(); }
}

// the smallest maps of the game with a door of their own and no scene of their own on arrival
function smallMaps(g) {
  const out = [];
  for (const m of g.maps) {
    const lay = g.r32(m.header);
    if (!lay || !g.ok(lay)) continue;
    const w = g.r32(lay), h = g.r32(lay + 4);
    if (!(w > 0 && h > 0 && w <= 64 && h <= 64) || !m.events || !g.ok(m.events) || !g.r8(m.events + 1)) continue;
    if (mapRoots(g, m).some((r) => r.src === 'frame' || r.src === 'arrival')) continue;
    // PLACE.smallSkip: a small map the bench cannot leave by teleport (a game's 53:7 keeps the player)
    if (PLACE.smallSkip?.includes(`${m.g}:${m.m}`)) continue;
    out.push({ g: m.g, m: m.m, name: m.name, w, h });
  }
  out.sort((a, b) => a.w * a.h - b.w * b.h || a.g - b.g || a.m - b.m);
  return out;
}

async function doors(t, states, netKey) {
  const g = loadGame(REC.id);
  const maps = smallMaps(g).slice(0, MAPS);
  const tag = `(3) door warps into small maps, @${netName(netKey)}`;
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot, net: NETS[netKey], apart: true });
  const arrived = [];
  try {
    await d.connect();
    await install(d);
    await d.step(60);
    for (const m of maps) {
      try {
        await teleport(d, d.A, m.g, m.m, 0, 0, { door: 0 });
        await teleport(d, d.B, m.g, m.m, 0, 0, { door: 0 });
        await d.step(240);
        arrived.push(`${m.name} ${m.g}.${m.m} ${m.w}x${m.h}`);
        // (4) each walks one tile (any way that moves): the sprite goes back to the partner's real tile
        for (const k of ['UP', 'LEFT', 'RIGHT', 'DOWN']) { const p = await pos(d.A); await d.walk(d.A, k, 1); const q = await pos(d.A); if (q.x !== p.x || q.y !== p.y) break; }
        await d.step(120);
      } catch (x) { t.note(`${tag}: ${m.name} ${m.g}.${m.m}: ${x.message}`); }
    }
    t.note(`${tag}: maps visited: ${arrived.join('; ')}`);
    t.check(`${tag}: the maps were reached`, arrived.length >= Math.min(3, maps.length), `${arrived.length} of ${maps.length}`);
    for (const [e, s] of await report(t, tag, d)) drawnCheck(t, tag, e.name, s, { minFrames: 100 });
  } finally { await d.close(); }
}

export default async function (t, states) {
  for (const netKey of ['0', '80']) {
    if (netKey !== '0' && !NETS[netKey]) continue;
    await loadAndWalk(t, states, netKey);
    await connection(t, states, netKey);
    await doors(t, states, netKey);
  }
}
