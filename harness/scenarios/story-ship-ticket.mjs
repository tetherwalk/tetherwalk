// SPDX-License-Identifier: GPL-3.0-or-later

// story-ship-ticket: story mode "together", the ticket guard of the S.S. Anne's pier. From the city both show their ticket together: with the
// partner elsewhere ashore the check is held. Then A is aboard and B, who lost a battle there alone, woke up in the Pokemon Center: A has to
// be able to step off the pier, and B has to be able to go back aboard while A stays on the ship.
// Invented setup: the ticket's flag and the teleports. The players walk with the game's keys.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, setFlag, setVar, varGet, pos, posStr } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { REC } from '../lib/addr.mjs';

export const title = "together: the S.S. Anne's ticket guard never keeps two players apart, and the boarding is for both";
export const skip = () => (['bpre', 'rr41'].includes(REC.id) ? undefined : `the maps and vars are FireRed (USA) and Radical Red's; the active ROM is ${REC.id}`);

const CITY = [3, 5], CENTER = [9, 1], HALL = [1, 5], SHIP = 1; // SHIP: the map group of the S.S. Anne's maps
const LATCH = 0x53, TICKET = 0x234; // VAR_VERMILION_CITY_TICKET_CHECK_TRIGGER (1: past the guard); FLAG_GOT_SS_TICKET
const on = (p, m) => p?.group === m[0] && p.map === m[1];
const aboard = (p) => p?.group === SHIP;
const free = async (e) => (await inOverworld(e)) && (await e.r8(A.sLockFieldControls)) === 0 && (await e.r8(A.sGlobalScriptContextStatus)) === 2;
const where = async (d) => `A ${posStr(await pos(d.A))} latch ${await varGet(d.A, LATCH)}, B ${posStr(await pos(d.B))} latch ${await varGet(d.B, LATCH)}`;

// `who` walk on in `dir` one tile at a time, reading on with A whatever talks, until `done` or `tries` are spent
async function go(d, who, dir, done, tries) {
  for (let i = 0; i < tries; i++) {
    if (await done()) return true;
    for (const e of d.all) if (!(await free(e))) await e.keys(KEY.A);
    await d.step(6);
    for (const e of d.all) await e.keys(0);
    await d.step(6);
    for (const e of who) if ((await free(e)) && !(await done())) await d.walk(e, dir);
  }
  return done();
}

// no keys, until both are free: a boarding or a step back off a tile is over
async function settle(d) {
  await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 600 });
  await d.step(120);
}

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  try {
    await d.connect();
    await setFlag(a, TICKET);
    await d.step(60);

    // the partner ashore, elsewhere: the first boarding waits for them
    await teleport(d, a, ...CITY, 23, 30);
    await teleport(d, b, ...CENTER, 7, 5);
    await go(d, [a], 'DOWN', async () => aboard(await pos(a)), 14);
    t.check('partner in the Center: the ticket is not shown alone', on(await pos(a), CITY) && (await varGet(a, LATCH)) === 0, await where(d));

    // both on the pier: one scene, seen by both
    await teleport(d, b, ...CITY, 22, 30);
    await teleport(d, a, ...CITY, 23, 30);
    const seen = [a.logs.length, b.logs.length];
    const both = await go(d, [a, b], 'DOWN', async () => aboard(await pos(a)) && aboard(await pos(b)), 60);
    const said = [a, b].map((e, i) => e.logs.slice(seen[i]).filter((l) => /lock-step|ferry|alone/.test(l)).slice(0, 4).join(' | '));
    t.check('together: both show the ticket and board', both, await where(d));
    t.check('together: the check is a scene of the two', said.some((s) => /lock-step/.test(s)), said.join(' // ') || 'nothing in the logs');

    // A stays aboard; B lost there alone, woke up in the Pokemon Center and comes back to the pier
    await settle(d);
    await teleport(d, a, ...HALL, 19, 3);
    await teleport(d, b, ...CENTER, 7, 5);
    await teleport(d, b, ...CITY, 23, 30);
    const back = await go(d, [b], 'DOWN', async () => aboard(await pos(b)), 40);
    t.check('A aboard: B shows the ticket alone and boards again', back, await where(d));
    t.check('A aboard: A is not touched by it', on(await pos(a), HALL) && (await free(a)) && (await varGet(a, LATCH)) === 1, await where(d));

    // B in the Center once more; A walks off the ship
    await settle(d);
    await teleport(d, b, ...CENTER, 7, 5);
    await setVar(a, LATCH, 1); // as A's own check left it
    await teleport(d, a, ...CITY, 23, 33);
    const off = await go(d, [a], 'UP', async () => (await pos(a))?.y <= 30, 12);
    t.check('B in the Center: A steps off the pier', off && on(await pos(a), CITY), await where(d));

    const errs = [...luaErrors(a), ...luaErrors(b)];
    t.check('no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}
