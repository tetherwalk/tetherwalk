// SPDX-License-Identifier: GPL-3.0-or-later

// story-museum-counter: story mode "together", the paid counter of Pewter's museum (FireRed) and Slateport's (Emerald). Its var only
// says that this player has paid on this visit: the counter's tiles set it and the city's arrival script clears it. With B in the
// Pokemon Center, A pays and goes in alone; B, walking out into the city, does not take A's ticket away, and pays for their own.
// Radical Red has moved the counter's tiles onto solid squares: nobody pays there.
// Invented setup: the teleports, and the var set by hand between the parts. The players walk and answer with the game's keys.
import { Duo } from '../lib/duo.mjs';
import { A, inOverworld, setVar, varGet, pos, posStr } from '../lib/game.mjs';
import { KEY } from '../lib/emu.mjs';
import { teleport } from '../lib/story-case.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { REC } from '../lib/addr.mjs';

const KANTO = { city: [3, 2], museum: [6, 0], center: [6, 5], paid: 0x61, door: [14, 8], y: 5, out: [17, 26] }; // VAR_MAP_SCENE_PEWTER_CITY_MUSEUM_1F
const HOENN = { city: [0, 1], museum: [9, 7], center: [9, 11], paid: 0xAA, door: [9, 8], y: 7, out: [19, 21] }; // VAR_SLATEPORT_MUSEUM_1F_STATE
const P = { bpre: KANTO, bpee: HOENN }[REC.id];

export const title = "together: a museum's counter never waits for the partner, and each player pays their own ticket";
export const skip = () => (P ? undefined : `the maps and vars are FireRed (USA) and Emerald's; the active ROM is ${REC.id}`);

const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sLockFieldControls)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2;
const where = async (d) => `A ${posStr(await pos(d.A))} paid ${await varGet(d.A, P.paid)}, B ${posStr(await pos(d.B))} paid ${await varGet(d.B, P.paid)}`;
const inside = async (e) => { const p = await pos(e); return p?.group === P.museum[0] && p.map === P.museum[1] && p.y < P.y; };

// `e` walks up past the counter, saying yes to whatever asks, until they are inside or `tries` are spent
async function enter(d, e, tries = 40) {
  for (let i = 0; i < tries && !(await inside(e)); i++) {
    if (await free(e)) { await d.walk(e, 'UP'); await d.step(6); continue; }
    await e.keys(KEY.A);
    await d.step(6);
    await e.keys(0);
    await d.step(6);
  }
  await d.until(() => free(e), { max: 600 });
  await d.step(60);
  return inside(e);
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  try {
    await d.connect();
    await teleport(d, b, ...P.center, 7, 5);
    await teleport(d, a, ...P.museum, ...P.door);
    const first = await enter(d, a);
    t.check('B in the Center: A pays and goes in alone', first && (await varGet(a, P.paid)) === 1, await where(d));
    await setVar(a, P.paid, 1); // as A's own ticket left it, whatever the check above says
    await d.step(120);
    t.check("A's ticket is not B's", (await varGet(b, P.paid)) === 0, await where(d));

    await setVar(b, P.paid, 0);
    await setVar(a, P.paid, 1);
    await teleport(d, b, ...P.city, ...P.out);
    await d.step(120);
    t.check("B comes out into the city: A's ticket still counts", (await varGet(a, P.paid)) === 1, await where(d));

    await teleport(d, a, ...P.center, 7, 5);
    await setVar(b, P.paid, 0);
    await teleport(d, b, ...P.museum, ...P.door);
    const second = await enter(d, b);
    t.check('A in the Center: B pays and goes in alone', second && (await varGet(b, P.paid)) === 1, await where(d));

    const errs = [...luaErrors(a), ...luaErrors(b)];
    t.check('no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}
