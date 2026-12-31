// SPDX-License-Identifier: GPL-3.0-or-later

// Fortree Gym's rotating gates for the walk: a search over the tile and the eight gates' orientations. The rules and tables
// are the game's own (pret's rotating_gate.c, reference only); the orientations are read from VAR_TEMP_0..3, one byte each.
import { DIRS } from './nav.mjs';

// x, y, shape (0-3 the L shapes, 4-7 the T shapes)
export const GATES = [[6, 7, 5], [9, 15, 5], [3, 19, 5], [2, 6, 4], [9, 12, 4], [6, 23, 4], [12, 22, 4], [6, 3, 3]];
// arms north, east, south, west at orientation 0, each [short, long]
const SHAPES = ['10100000', '11100000', '10110000', '11110000', '10101000', '11101000', '10111000', '10101100']
  .map((s) => [...s].map(Number));
const CW = 1, ACW = -1, N = 0, E = 1, S = 2, W = 3;
// [direction of the step]: 'column,row' inside the 4x4 around a gate -> [rotation, arm, long]
const PUSH = {
  UP: { '0,1': [CW, W, 1], '1,1': [CW, W, 0], '2,1': [ACW, E, 0], '3,1': [ACW, E, 1] },
  DOWN: { '0,2': [ACW, W, 1], '1,2': [ACW, W, 0], '2,2': [CW, E, 0], '3,2': [CW, E, 1] },
  LEFT: { '1,0': [ACW, N, 1], '1,1': [ACW, N, 0], '1,2': [CW, S, 0], '1,3': [CW, S, 1] },
  RIGHT: { '2,0': [CW, N, 1], '2,1': [CW, N, 0], '2,2': [ACW, S, 0], '2,3': [ACW, S, 1] },
};
// where an arm (per side of the gate as it stands) passes when it turns, short then long
const SWEEP = {
  [CW]: [[0, -1], [1, -2], [0, 0], [1, 0], [-1, 0], [-1, 1], [-1, -1], [-2, -1]],
  [ACW]: [[-1, -1], [-1, -2], [0, -1], [1, -1], [0, 0], [0, 1], [-1, 0], [-2, 0]],
};
const turn = (o, i) => (o >> (2 * i)) & 3;
export const pack = (orientations) => orientations.reduce((o, v, i) => o | ((v & 3) << (2 * i)), 0);

// The orientations after a step in `dir` onto (x, y), or null when a gate is in the way and cannot turn
export function step(m, o, dir, x, y) {
  for (const [i, [gx, gy, shape]] of GATES.entries()) {
    const push = PUSH[dir][`${x - gx + 2},${y - gy + 2}`];
    if (!push) continue;
    const [rot, arm, long] = push, at = turn(o, i);
    if (!SHAPES[shape][((arm - at + 4) % 4) * 2 + long]) continue;
    for (let side = 0; side < 4; side++) for (let j = 0; j < 2; j++) {
      if (!SHAPES[shape][side * 2 + j]) continue;
      const [dx, dy] = SWEEP[rot][2 * ((at + side) % 4) + j];
      if (m.col[(gy + dy) * m.w + gx + dx] === 1) return null;
    }
    return (o & ~(3 << (2 * i))) | (((at + rot + 4) % 4) << (2 * i));
  }
  return o;
}

// The directions from `from` to one of `goals` ({x, y}), or null. `blocked` is a Set of "x,y" (people)
export function solve(m, from, orientations, goals, blocked = new Set()) {
  const want = new Set(goals.map((g) => g.y * m.w + g.x));
  const key = (t, o) => t * 65536 + o;
  const start = [from.y * m.w + from.x, pack(orientations)];
  const seen = new Map([[key(...start), null]]), queue = [start];
  for (let head = 0; head < queue.length; head++) {
    const [t, o] = queue[head];
    if (want.has(t)) {
      const path = [];
      for (let k = key(t, o); seen.get(k); k = seen.get(k)[0]) path.push(seen.get(k)[1]);
      return path.reverse();
    }
    for (const [dir, [dx, dy]] of Object.entries(DIRS)) {
      const x = (t % m.w) + dx, y = Math.floor(t / m.w) + dy, nt = y * m.w + x;
      if (x < 0 || y < 0 || x >= m.w || y >= m.h || m.col[nt] !== 0 || blocked.has(`${x},${y}`)) continue;
      const no = step(m, o, dir, x, y);
      if (no === null || seen.has(key(nt, no))) continue;
      seen.set(key(nt, no), [key(t, o), dir]);
      queue.push([nt, no]);
    }
  }
  return null;
}

// The tiles a way (directions) goes over, the one it starts on included, as "x,y"
export function tilesOf(from, path) {
  let { x, y } = from;
  return [`${x},${y}`, ...path.map((dir) => { x += DIRS[dir][0]; y += DIRS[dir][1]; return `${x},${y}`; })];
}

// Two players face to face in a passage of one tile stop each other: the directions to the nearest tile off the partner's way,
// without crossing the partner's own tile, or null. `way` is tilesOf the partner's way, so its first tile is where they stand
export function refuge(m, from, orientations, way, blocked = new Set()) {
  const off = new Set(way), goals = [];
  for (let y = 0; y < m.h; y++) for (let x = 0; x < m.w; x++) if (m.col[y * m.w + x] === 0 && !off.has(`${x},${y}`)) goals.push({ x, y });
  return solve(m, from, orientations, goals, new Set([...blocked, way[0]]));
}
