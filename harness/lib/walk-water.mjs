// SPDX-License-Identifier: GPL-3.0-or-later

// Field moves for the walked playthroughs' route finder (lib/nav.mjs): getting on and off water, and the things a move clears
// out of the way. The numbers are the games' own behaviors and object graphics (pret, reference only), no address.
import { DIRS, behavior } from './nav.mjs';

const WATER = new Set([0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x18, 0x19, 0x1A, 0x22, 0x2A, 0x50, 0x51, 0x52, 0x53]);
export const isWater = (m, x, y) => WATER.has(behavior(m, x, y));
export const CUT_TREE = 82, SMASH_ROCK = 86; // object graphics

// The `extra` of findPath for a player who may surf: onto water from the shore (the move carries `hm: 'surf'`: face it and
// press A) and back onto land of the plain height, which the game does by itself
export function surfMoves(world, s, out) {
  const m = world.maps.get(s.map), here = isWater(m, s.x, s.y);
  for (const [dir, [dx, dy]] of Object.entries(DIRS)) {
    const x = s.x + dx, y = s.y + dy;
    if (x < 0 || y < 0 || x >= m.w || y >= m.h || m.col[y * m.w + x] !== 0 || out.some((o) => o.dir === dir)) continue;
    const e = m.elev[y * m.w + x];
    if (!here && isWater(m, x, y) && s.z === 3) out.push({ dir, to: { map: m.key, x, y, z: 1, hm: 'surf' } });
    else if (here && !isWater(m, x, y) && e === 3) out.push({ dir, to: { map: m.key, x, y, z: 3 } });
  }
}

// Deep water (dive), water that carries (currents, waterfalls), and the map connections that go under and up again
const DEEP = new Set([0x11, 0x12, 0x14]), NO_SURFACING = new Set([0x19, 0x2A]), WATERFALL = 0x13;
const CURRENTS = { 0x50: 'RIGHT', 0x51: 'LEFT', 0x52: 'UP', 0x53: 'DOWN' };
const DIVE = 5, EMERGE = 6;

// The `extra` of findPath with the water moves the party has. A move may carry `hm`: 'surf' and 'waterfall' are faced and
// answered with A, 'dive' is A where the player stands and 'emerge' is B
export function waterMoves({ surf, dive, waterfall, warps = {} } = {}) {
  return (world, s, out) => {
    const m = world.maps.get(s.map), own = warps[s.map], under = !!own?.emerge || m.connections.some((c) => c.dir === EMERGE);
    if (surf && !under) surfMoves(world, s, out);
    for (let i = out.length - 1; i >= 0; i--) {
      const { dir, to } = out[i];
      if (to.map !== s.map) continue;
      let { x, y } = to;
      if (behavior(m, x, y) === WATERFALL) {
        if (dir === 'LEFT' || dir === 'RIGHT' || (dir === 'UP' && !waterfall)) { out.splice(i, 1); continue; }
        while (behavior(m, x, y) === WATERFALL) y += DIRS[dir][1];
        out[i] = { dir, to: { ...to, y, ...(dir === 'UP' ? { hm: 'waterfall' } : {}) } };
        continue;
      }
      for (let n = 0; n < 200 && CURRENTS[behavior(m, x, y)]; n++) {
        const [dx, dy] = DIRS[CURRENTS[behavior(m, x, y)]], nx = x + dx, ny = y + dy;
        if (nx < 0 || ny < 0 || nx >= m.w || ny >= m.h || m.col[ny * m.w + nx] !== 0) break;
        x = nx; y = ny;
      }
      if (x !== to.x || y !== to.y) out[i] = { dir, to: { ...to, x, y } };
    }
    if (!dive) return;
    // by the map's connection the player keeps the tile; a warp set by script (`warps`) has its own
    const go = (kind, key, z) => {
      const set = own?.[kind === DIVE ? 'dive' : 'emerge'];
      const c = set ? { dest: set[0] } : m.connections.find((t) => t.dir === kind), n = c && world.maps.get(c.dest);
      const x = set ? set[1] : s.x, y = set ? set[2] : s.y;
      if (n && x < n.w && y < n.h && n.col[y * n.w + x] === 0) out.push({ dir: key, to: { map: n.key, x, y, z: z ?? n.elev[y * n.w + x], hm: kind === DIVE ? 'dive' : 'emerge' } });
    };
    if (!under && DEEP.has(behavior(m, s.x, s.y))) go(DIVE, 'A');
    if (under && !NO_SURFACING.has(behavior(m, s.x, s.y))) go(EMERGE, 'B', 1);
  };
}
