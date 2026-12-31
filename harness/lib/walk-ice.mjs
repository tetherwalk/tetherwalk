// SPDX-License-Identifier: GPL-3.0-or-later

// Sootopolis' gym: three sheets of thin ice, each to be trodden tile by tile, every tile once (a second step drops the walker
// to the floor below). The one way up is worked out here from the map's own tiles (behavior 0x26, pret), bottom sheet first
const THIN_ICE = 0x26;

// Every tile of one sheet once, from `from` (not ice) to a tile beside `to` (not ice)
function sheet(m, rows, from, to) {
  const ice = new Set();
  for (const y of rows) for (let x = 0; x < m.w; x++) if (m.beh[y * m.w + x] === THIN_ICE && !m.col[y * m.w + x]) ice.add(`${x},${y}`);
  const path = [], beside = ([x, y], [u, v]) => Math.abs(x - u) + Math.abs(y - v) === 1;
  // `ice` holds the tiles not yet trodden while searching
  const size = ice.size;
  const search = (at) => {
    if (path.length === size) return beside(at, to);
    for (const [dx, dy] of [[0, -1], [-1, 0], [1, 0], [0, 1]]) {
      const next = [at[0] + dx, at[1] + dy], key = next.join();
      if (!ice.has(key)) continue;
      ice.delete(key); path.push(next);
      if (search(next)) return true;
      ice.add(key); path.pop();
    }
    return false;
  };
  return search(from) ? path : null;
}

// The whole way up as a list of tiles, from the tile below the first sheet to the one in front of the leader
export function iceWay(m) {
  const x = 8, way = [[x, 20]];
  for (const [rows, last, stairs] of [[[17, 18, 19], 17, [16, 15]], [[12, 13, 14], 12, [11, 10]], [[6, 7, 8, 9], 6, [5, 4, 3]]]) {
    const path = sheet(m, rows, way.at(-1), [x, last - 1]);
    if (!path) throw new Error(`no way over the ice sheet of rows ${rows}`);
    way.push(...path, ...stairs.map((y) => [x, y]));
  }
  return way;
}
