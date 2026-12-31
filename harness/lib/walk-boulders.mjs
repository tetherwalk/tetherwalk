// SPDX-License-Identifier: GPL-3.0-or-later

// Strength's boulders for the walk: a search over the tile and where the boulders of this map stand. A push moves the boulder
// one tile and leaves the player where it was (the game's own rule, pret, reference only). One map at a time.
import { DIRS, behavior, neighbors } from './nav.mjs';

export const BOULDER = 87; // object graphics

// The moves from `from` to the first state `goal` accepts (it may be through a warp, on another map): [{ dir, push }], or
// null. `boulders` are [{ x, y }] and `blocked(x, y)` says what else stands on a tile. `clearable` are the tiles ('x,y') of
// what a field move clears (a rock to smash, a tree to cut): walked onto they are gone, and until then no boulder goes there.
// `held(x, y)` is a tile no boulder is pushed onto, though it is walked through: the partner stands on it
export function solveBoulders(world, from, boulders, goal, { blocked = () => false, extra, max = 200000, clearable = new Set(), held = () => false } = {}) {
  const m = world.maps.get(from.map), at = (x, y) => y * m.w + x;
  const key = (s, rocks, gone) => `${s.x},${s.y},${s.z}|${rocks.join()}|${gone.join(';')}`;
  const start = [from, boulders.map((b) => at(b.x, b.y)).sort((a, b) => a - b), []];
  const seen = new Map([[key(...start), null]]), queue = [start];
  const path = (k) => {
    const out = [];
    for (let v = seen.get(k); v; v = seen.get(v[0])) out.push(v[1]);
    return out.reverse();
  };
  for (let head = 0; head < queue.length && head < max; head++) {
    const [s, rocks, gone] = queue[head], here = key(s, rocks, gone), on = new Set(rocks);
    if (goal(s)) return path(here);
    const add = (to, now, went, move) => {
      const k = key(to, now, went);
      if (to.map !== from.map) {
        if (!goal(to)) return null;
        return [...path(here), move];
      }
      if (!seen.has(k)) { seen.set(k, [here, move]); queue.push([to, now, went]); }
      return null;
    };
    for (const step of neighbors(world, s, { blocked: (map, x, y) => map === from.map && (on.has(at(x, y)) || blocked(x, y)), extra })) {
      const t = `${step.to.x},${step.to.y}`, clears = step.to.map === from.map && clearable.has(t) && !gone.includes(t);
      const done = add(step.to, rocks, clears ? [...gone, t].sort() : gone, { dir: step.dir, hm: step.to.hm });
      if (done) return done;
    }
    for (const [dir, [dx, dy]] of Object.entries(DIRS)) {
      const x = s.x + dx, y = s.y + dy;
      if (x < 0 || y < 0 || x >= m.w || y >= m.h || !on.has(at(x, y))) continue;
      const bx = x + dx, by = y + dy;
      if (bx < 0 || by < 0 || bx >= m.w || by >= m.h || m.col[at(bx, by)] !== 0 || on.has(at(bx, by)) || blocked(bx, by) || held(bx, by)) continue;
      if (m.warps.some((w) => w.x === bx && w.y === by) || behavior(m, bx, by) === 0x80) continue;
      if (clearable.has(`${bx},${by}`) && !gone.includes(`${bx},${by}`)) continue;
      add(s, rocks.map((r) => (r === at(x, y) ? at(bx, by) : r)).sort((a, b) => a - b), gone, { dir, push: true });
    }
  }
  return null;
}
