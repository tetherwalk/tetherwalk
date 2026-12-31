// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-idle-trigger: a story trigger whose script would do nothing now stops no lone player (lib/follow.lua `idle`). Radical Red has
// one right in front of Celadon's Game Corner (map 3.6, tile (34,22), var 0x5040 = 0): with the fourth badge its script only releases
// the player and ends. (1) Without the badge the scene waits for both: A, alone on the map, is stepped back off the tile. (2) With
// the badge in both games A walks over the tile and in through the door, the partner still in Pallet Town.
// Invented memory setup (it does not exist in the game): both warped out of Pallet Town's house door (A to Celadon, two tiles east of
// the trigger) and the badge flag written by hand.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> node harness/run.mjs rr41-idle-trigger
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { pos, posStr, warpVia, setFlag } from '../lib/game.mjs';
import { REC } from '../lib/addr.mjs';

export const title = 'Radical Red: a trigger that would do nothing now (the Game Corner\'s door, fourth badge) stops no lone player';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only; the active ROM is ${REC.id}`;
  return undefined;
}

const CELADON = { group: 3, map: 6 };
const CORNER = { group: 10, map: 14 };
const START = { x: 36, y: 22 }, TRIGGER = { x: 34, y: 22 };
const BADGE4 = 0x823;

const on = (p, m) => !!p && p.group === m.group && p.map === m.map;

// A walks west a tile at a time toward the trigger; says whether it ever stood on it
async function west(d) {
  let stood = false;
  for (let i = 0; i < 5; i++) {
    await d.A.keys(KEY.LEFT);
    for (let f = 0; f < 18; f += 2) {
      await d.step(2);
      const p = await pos(d.A);
      if (p && p.x === TRIGGER.x && p.y === TRIGGER.y) { stood = true; break; }
    }
    await d.A.keys(0);
    await d.step(60); // a stopped step goes back by script
    const p = await pos(d.A);
    if (p.x === TRIGGER.x) break;
  }
  return stood;
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const at = await warpVia(d.A, CELADON.group, CELADON.map, START.x, START.y, { adv: (n) => d.step(n) });
    await d.step(120);
    t.check('A stands in Celadon by the Game Corner, B far away', on(at, CELADON) && !on(await pos(d.B), CELADON),
      `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`);

    const stood = await west(d);
    const before = await pos(d.A);
    t.check('(1) without the badge the trigger\'s scene waits for both: A is stepped back off the tile',
      stood && on(before, CELADON) && before.x === TRIGGER.x + 1 && before.y === TRIGGER.y, `stood on it ${stood}, A ${posStr(before)}`);

    for (const e of d.all) await setFlag(e, BADGE4);
    await d.step(60);
    await west(d);
    const over = await pos(d.A);
    t.check('(2) with the badge the lone player stays on the tile', on(over, CELADON) && over.x === TRIGGER.x && over.y === TRIGGER.y,
      `A ${posStr(over)}`);
    for (let i = 0; i < 4 && !on(await pos(d.A), CORNER); i++) await d.walk(d.A, 'UP', 1);
    await d.step(180);
    const inside = await pos(d.A);
    t.check('(2) and walks in through the Game Corner\'s door', on(inside, CORNER) && !on(await pos(d.B), CORNER),
      `A ${posStr(inside)}, B ${posStr(await pos(d.B))}`);
  } finally { await d.close(); }
}
