// SPDX-License-Identifier: GPL-3.0-or-later

// Route finder over the real maps of a Gen 3 game. The maps are read from the ROM bytes through tools/story-lib.mjs
// (`readWorld`); no ROM address is written here, only the layout of the game's own structures (pret, reference only).
// The search (`findPath`, `talkSpots`) works on plain map objects, so its tests need no ROM.
//
// World: { maps: Map<key, map>, rules }; map: { key, name, w, h, col, elev, beh, warps, connections, objects }.
// One search over states (map, x, y, elevation) crosses doors, warps, map borders and ledges.

export const DIRS = { DOWN: [0, 1], UP: [0, -1], LEFT: [-1, 0], RIGHT: [1, 0] };
const OPPOSITE = { DOWN: 'UP', UP: 'DOWN', LEFT: 'RIGHT', RIGHT: 'LEFT' };
const CONNECTION_DIR = { 1: 'DOWN', 2: 'UP', 3: 'LEFT', 4: 'RIGHT' };
const DYNAMIC = '127.127'; // a warp whose destination a script sets: never taken by a route

// Metatile behaviors: the same numbers in both games, except the directional stair warps (FireRed only)
const BASE_RULES = {
  blocks: { 0x30: ['RIGHT'], 0x31: ['LEFT'], 0x32: ['UP'], 0x33: ['DOWN'], 0x34: ['UP', 'RIGHT'], 0x35: ['UP', 'LEFT'], 0x36: ['DOWN', 'RIGHT'], 0x37: ['DOWN', 'LEFT'] },
  ledges: { 0x38: 'RIGHT', 0x39: 'LEFT', 0x3A: 'UP', 0x3B: 'DOWN' },
  arrows: { 0x62: 'RIGHT', 0x63: 'LEFT', 0x64: 'UP', 0x65: 'DOWN' },
  stairs: {},
  door: 0x69, counter: 0x80, grass: [0x02],
  stepWarps: [0x60, 0x61, 0x66, 0x67, 0x68, 0x6A, 0x6B],
};
const isDoor = (r, beh) => beh === r.door || r.doors?.includes(beh);
export const RULES = {
  // 0x6C: a door in the water (into Sootopolis's and the Seafloor Cavern's underwater passages)
  // 0x6D and 0x6E: two more south arrows, Emerald only (0x6E is the way from Route 104's north half into the woods)
  emerald: { ...BASE_RULES, doors: [0x8D], stepWarps: [...BASE_RULES.stepWarps, 0x0E, 0x29, 0x6C], arrows: { ...BASE_RULES.arrows, 0x6D: 'DOWN', 0x6E: 'DOWN' }, attrAt: 16, attrBytes: 2, primaryMetatiles: 512 },
  // spin: the arrows of the Rocket Hideout and Viridian's gym carry the player until a stop tile or a wall
  frlg: { ...BASE_RULES, attrAt: 20, attrBytes: 4, primaryMetatiles: 640, stairs: { 0x6C: 'RIGHT', 0x6D: 'LEFT', 0x6E: 'RIGHT', 0x6F: 'LEFT' },
    water: [0x10, 0x11, 0x12, 0x15, 0x1A, 0x1B], spin: { 0x54: 'RIGHT', 0x55: 'LEFT', 0x56: 'UP', 0x57: 'DOWN' }, stop: 0x58 },
};

const inside = (m, x, y) => x >= 0 && y >= 0 && x < m.w && y < m.h;
const at = (m, x, y) => y * m.w + x;
export const behavior = (m, x, y) => (inside(m, x, y) ? m.beh[at(m, x, y)] : 0);
export const isGrass = (world, m, x, y) => world.rules.grass.includes(behavior(m, x, y));
const warpAt = (m, x, y) => m.warps.find((w) => w.x === x && w.y === y);

// The elevation after stepping on (x, y), or null when the elevations do not meet
function climb(m, x, y, z) {
  const e = m.elev[at(m, x, y)];
  if (z !== 0 && e !== 0 && e !== 15 && e !== z) return null;
  return e === 15 ? z : e;
}

function enter(world, m, x, y, z, dir, blocked) {
  if (!inside(m, x, y) || m.col[at(m, x, y)] !== 0) return null;
  if (world.rules.blocks[behavior(m, x, y)]?.includes(OPPOSITE[dir])) return null;
  if (blocked?.(m.key, x, y)) return null;
  return climb(m, x, y, z);
}

// Where a warp leaves the player: on the destination warp's tile, or one tile below a door (the game walks out of it)
function arrive(world, warp, from) {
  if (!warp || warp.dest === DYNAMIC) return null;
  const m = world.maps.get(warp.dest), to = m?.warps[warp.warpId];
  if (!to) return null;
  const y = isDoor(world.rules, behavior(m, to.x, to.y)) ? to.y + 1 : to.y;
  if (!inside(m, to.x, y)) return null;
  const e = m.elev[at(m, to.x, y)];
  return { map: m.key, x: to.x, y, z: e === 15 ? from.z : e };
}

// Where the spin tiles carry a player who stepped on one at `from`
function slide(world, m, from, blocked) {
  const r = world.rules;
  let cur = from, dir = r.spin[behavior(m, from.x, from.y)];
  for (let n = 0; n < 200; n++) {
    const x = cur.x + DIRS[dir][0], y = cur.y + DIRS[dir][1], z = enter(world, m, x, y, cur.z, dir, blocked);
    if (z === null) return cur;
    cur = { map: m.key, x, y, z };
    const beh = behavior(m, x, y);
    if (beh === r.stop) return cur;
    dir = r.spin[beh] ?? dir;
  }
  return cur;
}

// Every move from state s: [{ dir, to: { map, x, y, z }, surf? }]. With `surf` the water is taken too: `surf: true` marks the
// move onto it from land, which the game asks about first (A, facing the water). `extra(world, s, moves)` may add moves of
// its own (field moves: lib/walk-water.mjs)
export function neighbors(world, s, { blocked, surf, extra } = {}) {
  const m = world.maps.get(s.map), r = world.rules, here = behavior(m, s.x, s.y), out = [];
  for (const [dir, [dx, dy]] of Object.entries(DIRS)) {
    // an arrow or a stair warp under the player's feet: pressing its direction takes it
    if ((r.arrows[here] === dir || r.stairs[here] === dir) && warpAt(m, s.x, s.y)) {
      const to = arrive(world, warpAt(m, s.x, s.y), s);
      if (to) { out.push({ dir, to }); continue; }
    }
    if (r.blocks[here]?.includes(dir)) continue;
    const x = s.x + dx, y = s.y + dy;
    if (!inside(m, x, y)) {
      for (const c of m.connections) {
        if (CONNECTION_DIR[c.dir] !== dir) continue;
        const n = world.maps.get(c.dest);
        if (!n) continue;
        const nx = dir === 'UP' || dir === 'DOWN' ? s.x - c.offset : dir === 'LEFT' ? n.w - 1 : 0;
        const ny = dir === 'LEFT' || dir === 'RIGHT' ? s.y - c.offset : dir === 'UP' ? n.h - 1 : 0;
        const z = enter(world, n, nx, ny, s.z, dir, blocked);
        if (z !== null) { out.push({ dir, to: { map: n.key, x: nx, y: ny, z } }); break; }
      }
      continue;
    }
    const beh = behavior(m, x, y), warp = warpAt(m, x, y);
    if (surf && r.water) { // on from the shore (elevation 3) and back to it
      const wet = r.water.includes(beh), swimming = r.water.includes(here);
      if (wet !== swimming && m.col[at(m, x, y)] === 0 && !blocked?.(m.key, x, y)) {
        if (wet && s.z === 3) { out.push({ dir, to: { map: m.key, x, y, z: m.elev[at(m, x, y)] }, surf: true }); continue; }
        if (swimming && m.elev[at(m, x, y)] === 3) { out.push({ dir, to: { map: m.key, x, y, z: 3 } }); continue; }
      }
    }
    if (r.ledges[beh]) { // jumped in its own direction only, two tiles
      if (r.ledges[beh] !== dir) continue;
      const lx = x + dx, ly = y + dy;
      if (inside(m, lx, ly) && m.col[at(m, lx, ly)] === 0 && !blocked?.(m.key, lx, ly)) out.push({ dir, to: { map: m.key, x: lx, y: ly, z: m.elev[at(m, lx, ly)] } });
      continue;
    }
    if (isDoor(r, beh) && warp) { // a door is solid: walking up into it takes its warp
      const to = dir === 'UP' ? arrive(world, warp, s) : null;
      if (to) out.push({ dir, to });
      continue;
    }
    const z = enter(world, m, x, y, s.z, dir, blocked);
    if (z === null) continue;
    if (warp && r.stepWarps.includes(beh)) {
      const to = arrive(world, warp, { ...s, z });
      if (to) out.push({ dir, to });
      continue;
    }
    out.push({ dir, to: r.spin?.[beh] ? slide(world, m, { map: m.key, x, y, z }, blocked) : { map: m.key, x, y, z } });
  }
  extra?.(world, s, out);
  return out;
}

const keyOf = (s) => `${s.map}|${s.x}|${s.y}|${s.z}`;

// The cheapest way from `start` to the first state `goal(state)` accepts: the list of moves ([] when start is one), or null.
// `blocked(mapKey, x, y)` marks tiles another object stands on. Every move costs 1 plus `cost(state)` of the tile moved to
// (a whole number >= 0: a trainer's line of sight, grass), so without `cost` this is breadth first.
export function findPath(world, start, goal, { blocked, cost, surf, extra, max = 400000 } = {}) {
  if (!world.maps.has(start.map)) return null;
  if (goal(start)) return [];
  const best = new Map([[keyOf(start), 0]]), prev = new Map([[keyOf(start), null]]);
  const buckets = [[start]];
  let seen = 0;
  for (let d = 0; d < buckets.length && seen < max; d++) {
    for (const s of buckets[d] ?? []) {
      if (best.get(keyOf(s)) !== d) continue; // reached more cheaply since it was queued
      seen++;
      if (goal(s)) {
        const path = [];
        for (let p = prev.get(keyOf(s)); p; p = prev.get(keyOf(p.from))) path.push({ dir: p.step.dir, from: p.from, to: p.step.to, ...(p.step.surf && { surf: true }) });
        return path.reverse();
      }
      for (const step of neighbors(world, s, { blocked, surf, extra })) {
        const k = keyOf(step.to), next = d + 1 + (cost?.(step.to) ?? 0);
        if (best.has(k) && best.get(k) <= next) continue;
        best.set(k, next); prev.set(k, { from: s, step });
        (buckets[next] ??= []).push(step.to);
      }
    }
  }
  return null;
}

// The tiles the map's objects take and the ones its trainers watch. `live` are the objects on screen
// ({ lid, x, y }, where they stand now); `shown(o)` says whether an object of the ROM's list exists (its hide flag is clear).
// An object on screen counts where it stands, one not on screen where the ROM places it.
export function occupied(m, { live = [], shown = () => true } = {}) {
  const tiles = new Set(), sight = new Set();
  const on = new Map(live.map((o) => [o.lid, o]));
  const all = m.objects.filter((o) => on.has(o.lid) || shown(o)).map((o) => ({ ...o, ...on.get(o.lid) }));
  for (const o of live) if (!m.objects.some((t) => t.lid === o.lid)) all.push(o);
  for (const o of all) tiles.add(`${o.x},${o.y}`);
  for (const o of all) {
    if (!o.trainerType || !o.range) continue;
    // a trainer who faces one way watches that way; one who turns or walks may watch any of the four
    const facing = FACES[o.moveType];
    for (const [dir, [dx, dy]] of Object.entries(DIRS)) {
      if (facing && facing !== dir) continue;
      for (let i = 1; i <= o.range; i++) {
        const x = o.x + dx * i, y = o.y + dy * i;
        if (!inside(m, x, y) || m.col[at(m, x, y)] !== 0 || tiles.has(`${x},${y}`)) break;
        sight.add(`${x},${y}`);
      }
    }
  }
  return { tiles, sight };
}
// MOVEMENT_TYPE_FACE_UP, _DOWN, _LEFT, _RIGHT (pret include/constants/event_object_movement.h)
const FACES = { 7: 'UP', 8: 'DOWN', 9: 'LEFT', 10: 'RIGHT' };

// Where to stand to talk to what is at (ox, oy): next to it, or two tiles away across a counter, facing it
export function talkSpots(world, m, ox, oy) {
  const out = [];
  for (const [dir, [dx, dy]] of Object.entries(DIRS)) {
    const n = behavior(m, ox - dx, oy - dy) === world.rules.counter ? 2 : 1, x = ox - dx * n, y = oy - dy * n;
    if (inside(m, x, y) && m.col[at(m, x, y)] === 0) out.push({ x, y, dir });
  }
  return out;
}

// The ROM reader. `g` is tools/story-lib.mjs loadGame(id); `family` picks the rules ('emerald' or 'frlg')
export function readWorld(g, family) {
  const rules = RULES[family];
  if (!rules) throw new Error(`no route rules for the ${family} family`);
  const maps = new Map();
  // a layout's size, collision, elevation and behaviors
  const read = (layout) => {
    if (!g.ok(layout)) return null;
    const w = g.r32(layout), h = g.r32(layout + 4), cells = g.r32(layout + 12);
    if (!(w > 0 && h > 0 && w <= 1024 && h <= 1024) || !g.ok(cells)) return null;
    const attrs = [g.r32(layout + 16), g.r32(layout + 20)].map((t) => (g.ok(t) ? g.r32(t + rules.attrAt) : 0));
    const behaviorOf = (id) => {
      const second = id >= rules.primaryMetatiles, a = attrs[second ? 1 : 0] + (id - (second ? rules.primaryMetatiles : 0)) * rules.attrBytes;
      return rules.attrBytes === 4 ? g.r32(a) & 0x1ff : g.r16(a) & 0xff;
    };
    const m = { w, h, col: new Uint8Array(w * h), elev: new Uint8Array(w * h), beh: new Uint16Array(w * h), behaviorOf };
    for (let i = 0; i < w * h; i++) {
      const v = g.r16(cells + i * 2);
      m.col[i] = (v >> 10) & 3; m.elev[i] = v >> 12; m.beh[i] = behaviorOf(v & 0x3ff);
    }
    return m;
  };
  for (const src of g.maps) {
    const grid = read(g.r32(src.header));
    if (!grid) continue;
    const m = { key: src.key, name: src.name, ...grid, warps: [], connections: [], objects: [] };
    const ev = src.events;
    if (g.ok(ev)) {
      const nObj = g.r8(ev), nWarp = g.r8(ev + 1), pObj = g.r32(ev + 4), pWarp = g.r32(ev + 8);
      for (let i = 0; i < nObj && g.ok(pObj); i++) {
        const a = pObj + i * 24;
        if (g.r8(a + 2) === 255) continue; // a clone of a neighbouring map's object
        m.objects.push({ lid: g.r8(a), gfx: g.r8(a + 1), x: g.s16(a + 4), y: g.s16(a + 6), moveType: g.r8(a + 9), trainerType: g.r16(a + 12), range: g.r16(a + 14), script: g.r32(a + 16), flag: g.r16(a + 20) });
      }
      for (let i = 0; i < nWarp && g.ok(pWarp); i++) {
        const a = pWarp + i * 8;
        m.warps.push({ x: g.s16(a), y: g.s16(a + 2), warpId: g.r8(a + 5), dest: `${g.r8(a + 7)}.${g.r8(a + 6)}` });
      }
    }
    const conn = g.r32(src.header + 12);
    if (g.ok(conn)) {
      const n = g.r32(conn), list = g.r32(conn + 4);
      for (let i = 0; i < n && i < 16 && g.ok(list); i++) {
        const a = list + i * 12;
        m.connections.push({ dir: g.r8(a), offset: g.r32(a + 4) | 0, dest: `${g.r8(a + 8)}.${g.r8(a + 9)}` });
      }
    }
    maps.set(m.key, m);
  }
  // a map whose own script puts another layout in place of the ROM's header: `table` is the game's table of layouts
  const relayout = (key, table, id) => Object.assign(maps.get(key), read(g.r32(table + (id - 1) * 4)));
  return { maps, rules, relayout };
}
