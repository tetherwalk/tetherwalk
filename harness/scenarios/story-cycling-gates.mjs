// SPDX-License-Identifier: GPL-3.0-or-later

// story-cycling-gates: story mode "together", the two gates of the Cycling Road (Routes 16 and 18). The tiles at each door of a gate only
// say on which side of it this player is. With B in Celadon's Pokemon Center, A rides in through one gate and out through the other, alone;
// B, on foot on the town's side of Route 16 meanwhile, stays on foot.
// Invented setup: the bicycle's flag, Radical Red's two badges, the side var set by hand between the parts and the teleports. The players walk with the game's keys.
import { Duo } from '../lib/duo.mjs';
import { A, inOverworld, flag, setFlag, setVar, varGet, pos, posStr } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { REC } from '../lib/addr.mjs';

export const title = "together: the Cycling Road's gates never wait for the partner, and only who rides in rides";
export const skip = () => (['bpre', 'rr41'].includes(REC.id) ? undefined : `the maps and vars are FireRed (USA) and Radical Red's; the active ROM is ${REC.id}`);

const CENTER = [10, 12], GATE16 = [25, 1], GATE18 = [26, 0], ROUTE16 = [3, 34], ROUTE18 = [3, 36];
const SIDE = 0x5E, BICYCLE = 0x271, RIDING = 0x830; // VAR_MAP_SCENE_ROUTE16 (1: on the Cycling Road); FLAG_GOT_BICYCLE; FLAG_SYS_ON_CYCLING_ROAD
const BADGES = [0x823, 0x825]; // Radical Red's own guard, one tile inside the Route 16 gate, lets nobody by without these two
const BIKES = 0x06; // gPlayerAvatar.flags: Mach or Acro bike
const on = (p, m) => p?.group === m[0] && p.map === m[1];
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sLockFieldControls)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2;
const riding = async (e) => ((await e.r8(A.gPlayerAvatar)) & BIKES) !== 0;
const one = async (e) => `${posStr(await pos(e))} side ${await varGet(e, SIDE)} ${(await riding(e)) ? 'on the bike' : 'on foot'}${(await flag(e, RIDING)) ? ', may not get off' : ''}`;
const where = async (d) => `A ${await one(d.A)}, B ${await one(d.B)}`;

// A walks on in `dir` one tile at a time until the map is `to`, or `tries` are spent
async function through(d, dir, to, tries = 24) {
  for (let i = 0; i < tries && !on(await pos(d.A), to); i++) {
    if (await free(d.A)) await d.walk(d.A, dir);
    else await d.step(12);
  }
  await d.until(() => free(d.A), { max: 600 });
  await d.step(60);
  return on(await pos(d.A), to);
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  try {
    await d.connect();
    await setFlag(a, BICYCLE);
    if (REC.id === 'rr41') for (const badge of BADGES) await setFlag(a, badge);
    await d.step(60);
    await teleport(d, b, ...CENTER, 7, 5);

    await teleport(d, a, ...GATE16, 9, 12);
    const into = await through(d, 'LEFT', ROUTE16);
    t.check('B in the Center: A goes through the Route 16 gate and rides', into && (await riding(a)) && (await varGet(a, SIDE)) === 1, await where(d));

    await setVar(a, SIDE, 1); // as A's own way in left it, whatever the check above says
    await d.step(60);
    await teleport(d, b, ...ROUTE16, 32, 13);
    await teleport(d, b, ...GATE16, 9, 12);
    await teleport(d, b, ...ROUTE16, 32, 13);
    t.check("B on the town's side of Route 16 stays on foot", !(await riding(b)) && !(await flag(b, RIDING)) && (await varGet(b, SIDE)) === 0, await where(d));

    await teleport(d, b, ...CENTER, 7, 5);
    await setVar(a, SIDE, 1);
    await teleport(d, a, ...GATE18, 4, 6);
    const out = await through(d, 'RIGHT', ROUTE18);
    t.check('B in the Center: A leaves through the Route 18 gate', out && (await varGet(a, SIDE)) === 0 && !(await flag(a, RIDING)), await where(d));

    const errs = [...luaErrors(a), ...luaErrors(b)];
    t.check('no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}
