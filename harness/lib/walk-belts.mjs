// SPDX-License-Identifier: GPL-3.0-or-later

// Mossdeep Gym's belts for the walk: a search over the tile and where the objects on the coloured arrows stand. The rule is
// the game's own (pret's rotating_tile_puzzle.c, reference only): a floor switch of one colour moves every object standing
// on an arrow of that colour one tile the arrow's way.
import { neighbors } from './nav.mjs';

const FIRST = 0x250, ROW = 8, STEPS = [[1, 0], [0, 1], [-1, 0], [0, -1]];
// x, y and colour (yellow, blue, green, purple, red) of the gym's floor switches
export const BELT_SWITCHES = [[3, 30, 0], [2, 21, 0], [8, 10, 1], [6, 7, 1], [15, 34, 2], [23, 24, 3], [23, 21, 3], [8, 6, 4]];
// stepping there throws the player back to the door: kept off unless it is where the walk wants to go (the way out)
const THROWN = [21, 6];

// `ids` are the map's metatile ids row by row, `objects` [{ x, y }] what stands on it, `spots` the tiles to arrive at.
// The moves to the first of them, as [state key, direction] with the key of `beltKey`, or null
export function solveBelts(world, from, ids, objects, spots, { max = 1500000 } = {}) {
  const m = world.maps.get(from.map), at = (x, y) => y * m.w + x;
  const configs = [], known = new Map();
  const intern = (tiles) => {
    const k = tiles.join();
    if (!known.has(k)) { known.set(k, configs.length); configs.push({ tiles, on: new Set(tiles), next: [] }); }
    return known.get(k);
  };
  const turned = (c, colour) => configs[c].next[colour] ??= intern(configs[c].tiles.map((t) => {
    const arrow = ids[t] - FIRST - colour * ROW;
    if (arrow < 0 || arrow > 3) return t;
    return t + STEPS[arrow][0] + STEPS[arrow][1] * m.w;
  }));
  const start = intern(objects.map((o) => at(o.x, o.y)));
  const keyOf = (s, c) => beltKey(s, configs[c].tiles.map((t) => [t % m.w, Math.floor(t / m.w)]));
  const goal = (s) => spots.some((t) => t.x === s.x && t.y === s.y);
  const seen = new Map([[`${from.x},${from.y},${start}`, null]]), queue = [[from, start, null]];
  for (let head = 0; head < queue.length && head < max; head++) {
    const node = queue[head], [s, c] = node;
    if (goal(s)) {
      const out = [];
      for (let n = node; n[2]; n = n[2][0]) out.push([keyOf(n[2][0][0], n[2][0][1]), n[2][1]]);
      return out.reverse();
    }
    const { on } = configs[c];
    for (const { dir, to } of neighbors(world, s, { blocked: (map, x, y) => on.has(at(x, y)) || (x === THROWN[0] && y === THROWN[1] && !goal({ x, y })) })) {
      if (to.map !== from.map) continue;
      const sw = BELT_SWITCHES.find(([x, y]) => x === to.x && y === to.y);
      const now = sw ? turned(c, sw[2]) : c, k = `${to.x},${to.y},${now}`;
      if (!seen.has(k)) { seen.set(k, true); queue.push([to, now, [node, dir]]); }
    }
  }
  return null;
}

// what a state of the walk is known by: the tile and where every object stands
export const beltKey = (s, objects) => `${s.x},${s.y}|${objects.map(([x, y]) => `${x}.${y}`).join()}`;
