// SPDX-License-Identifier: GPL-3.0-or-later

// Stages a walked playthrough's state at a later story moment, when the walk cannot (or need not) get there by itself:
// both games are loaded from <dir>/after-<from>-{A,B}.ss0, put on one tile each of a map by the bench's warp (it does not
// exist in the game) and saved as <dir>/after-<to>-{A,B}.ss0, for `walkthrough*.mjs --from`.
//   node harness/stage-state.mjs <dir> <from> <to> <group> <map> <x> <y> [doorX doorY KEY]
// (B stands one tile to the right; the door is the warp the bench goes through: from <doorX,doorY> pressing KEY)
import { join } from 'node:path';
import { Duo } from './lib/duo.mjs';
import { warpVia } from './lib/game.mjs';

const [dir, from, to, ...at] = process.argv.slice(2);
const [group, map, x, y, dx, dy] = at.map(Number), key = at[6];
const door = key ? { door: [dx, dy], key } : {};
const file = (leg, n) => join(dir, `after-${leg}-${n}.ss0`);
const d = await Duo.start({ apart: true, stateA: file(from, 'A'), stateB: file(from, 'B') });
try {
  await d.connect();
  for (const [k, e] of [d.B, d.A].entries()) await warpVia(e, group, map, x + (k === 0 ? 1 : 0), y, { ...door, adv: (n) => d.step(n) });
  await d.step(300);
  await d.A.save(file(to, 'A')); await d.B.save(file(to, 'B'));
} finally { await d.close(); }
