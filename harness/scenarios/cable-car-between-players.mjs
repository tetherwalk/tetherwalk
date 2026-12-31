// SPDX-License-Identifier: GPL-3.0-or-later

// cable-car-between-players: Emerald, story mode "together", the players parted by the cable car of Route 112 (its ledges only go down, so
// the car is the one way back up to Lavaridge).
//   (1) A in the lower station, B in Lavaridge's gym after the leader, the rival's scene due outside: A rides up alone, goes down Jagged
//       Pass and into Lavaridge, B comes out, and the scene plays for both.
//   (2) A in the lower station, B on Mt. Chimney: B goes down Jagged Pass to A without being asked to, nobody having the Magma Emblem.
//   (3) side by side: A's ride is A's alone (B is not taken, its travel state does not move); B rides after.
//   (4) what must stay shut: with the Magma Emblem in the bag Jagged Pass changes the story on arrival, so A alone is held there; and the
//       gym's door stays shut for B while A is far.
// By keys alone from the setup on, but for the walks between two doors of one map (teleports). Invented setup: the story vars, the teleports.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A as SYM, inOverworld, setVar, varGet, pos, posStr, givePokemon, giveItem } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { PLACE, FAMILY } from '../lib/addr.mjs';

export const title = 'together: two players parted by the cable car of Route 112 can always reach each other';
export const skip = () => (FAMILY === 'emerald' && !PLACE.sharedScene && !PLACE.opening ? undefined : 'Emerald only: the cable car');

const LOW = [19, 0], HIGH = [19, 1], GYM = [4, 1], CHIMNEY = [24, 12], JAGGED = [24, 13], ROUTE = [0, 27], TOWN = [0, 12];
const CAR = 0xA3, PASS = 0xC8, LAVARIDGE = 0x53; // VAR_CABLE_CAR_STATION_STATE, VAR_JAGGED_PASS_STATE, VAR_LAVARIDGE_TOWN_STATE (- 0x4000)
const EMBLEM = 375; // ITEM_MAGMA_EMBLEM
const at = (p, [g, m]) => p?.group === g && p.map === m;
const ready = async (e) => (await inOverworld(e)) && (await e.r8(SYM.sLockFieldControls)) === 0 && (await e.r8(SYM.sGlobalScriptContextStatus)) === 2;
const where = async (d) => (await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))} car ${await varGet(e, CAR)} pass ${await varGet(e, PASS)} town ${await varGet(e, LAVARIDGE)} ${(await ready(e)) ? 'free' : 'busy'}`))).join('; ');
const said = (e, n) => e.logs.slice(n).filter((l) => !/coop-(status|part)|coop-settings/.test(l)).slice(-4).join(' | ').slice(0, 500);

async function press(d, e, key, frames = 40) { await e.keys(key); await d.step(frames); await e.keys(0); await d.step(60); }
const settle = (d, es = d.all) => d.until(async () => { for (const e of es) if (!(await ready(e))) return false; return true; }, { max: 1200 });

/** Talks to the attendant in front with A held and let go until the car has taken e to `to` and the walk out is over. */
async function ride(d, e, to, max = 4000) {
  await press(d, e, KEY.UP, 6);
  return d.until(async () => {
    if (at(await pos(e), to)) return (await ready(e)) && (await varGet(e, CAR)) === 0;
    await e.keys(KEY.A); await d.step(6); await e.keys(0); await d.step(10);
    return false;
  }, { max });
}

async function start(states, town) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  for (const e of d.all) { await givePokemon(e); await setVar(e, LAVARIDGE, town); await setVar(e, PASS, 0); }
  await d.step(120);
  return d;
}

/** From Mt. Chimney's station (e has just walked out of the car) down to the bottom of Jagged Pass and out on Route 112. */
async function down(d, e) {
  if (at(await pos(e), HIGH)) {
    await teleport(d, e, ...HIGH, 6, 10);
    await press(d, e, KEY.DOWN, 60);
    await settle(d, [e]);
  }
  if (!at(await pos(e), CHIMNEY)) return false;
  await teleport(d, e, ...CHIMNEY, 20, 40);
  await press(d, e, KEY.DOWN, 60);
  await settle(d, [e]);
  if (!at(await pos(e), JAGGED)) return false;
  await teleport(d, e, ...JAGGED, 14, 39);
  await press(d, e, KEY.DOWN, 60);
  await settle(d, [e]);
  return at(await pos(e), ROUTE);
}

async function gym(t, states) {
  const d = await start(states, 1), { A: a, B: b } = d;
  try {
    await teleport(d, b, ...GYM, 13, 17);
    await teleport(d, a, ...LOW, 6, 7);
    const na = a.logs.length, nb = b.logs.length;
    t.check('(1) setup: A in the lower station, B in the gym, the scene outside due', at(await pos(a), LOW) && at(await pos(b), GYM) && (await varGet(b, LAVARIDGE)) === 1, await where(d));
    await press(d, b, KEY.DOWN, 60);
    t.check('(4) the gym\'s door stays shut for B while A is far', at(await pos(b), GYM), await where(d));
    const up = await ride(d, a, HIGH);
    t.check('(1) the attendant takes A up alone', up >= 0, `${await where(d)}; A: ${said(a, na)}; B: ${said(b, nb)}`);
    if (up < 0) return;
    const out = await down(d, a);
    t.check('(1) A goes down Jagged Pass to the upper side of Route 112', out, `${await where(d)}; A: ${said(a, na)}`);
    if (!out) return;
    await teleport(d, a, ...ROUTE, 1, 50);
    await d.walk(a, 'LEFT', 3);
    await d.step(60);
    t.check('(1) A gets into Lavaridge, and the scene waits', at(await pos(a), TOWN) && (await varGet(a, LAVARIDGE)) === 1, `${await where(d)}; A: ${said(a, na)}`);
    await press(d, b, KEY.DOWN, 60);
    t.check('(1) B comes out of the gym', at(await pos(b), TOWN), `${await where(d)}; B: ${said(b, nb)}`);
    // A walks up to B's side, as somebody would who sees the other one waiting
    const over = await d.until(async () => {
      for (const e of d.all) await e.keys(KEY.A);
      await d.step(6);
      for (const e of d.all) await e.keys(0);
      await d.step(6);
      if ((await varGet(a, LAVARIDGE)) === 2 && (await varGet(b, LAVARIDGE)) === 2) return (await ready(a)) && (await ready(b));
      if ((await ready(a)) && (await ready(b)) && at(await pos(a), TOWN) && (await pos(a)).x > 9) await teleport(d, a, ...TOWN, 8, 16, { scene: true });
      return false;
    }, { max: 9000 });
    t.check('(1) the scene plays for both', over >= 0, `${await where(d)}; A: ${said(a, na)}; B: ${said(b, nb)}`);
    const errs = [...luaErrors(a), ...luaErrors(b)];
    t.check('(1) no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}

async function chimney(t, states) {
  const d = await start(states, 2), { A: a, B: b } = d;
  try {
    await teleport(d, a, ...LOW, 6, 7);
    await teleport(d, b, ...CHIMNEY, 20, 39);
    const nb = b.logs.length;
    t.check('(2) setup: A in the lower station, B on Mt. Chimney', at(await pos(a), LOW) && at(await pos(b), CHIMNEY), await where(d));
    const out = await down(d, b);
    t.check('(2) B goes down Jagged Pass to Route 112', out && (await varGet(b, PASS)) === 0, `${await where(d)}; B: ${said(b, nb)}`);
    // (4) the same crossing with the emblem in the bag: it does change the story, and nobody waits for B
    await teleport(d, b, ...CHIMNEY, 20, 40);
    await giveItem(b, EMBLEM, 1);
    await d.step(60);
    await press(d, b, KEY.DOWN, 60);
    t.check('(4) with the Magma Emblem Jagged Pass is a story moment: B alone is held', at(await pos(b), CHIMNEY) && (await varGet(b, PASS)) === 0, await where(d));
  } finally { await d.close(); }
}

async function beside(t, states) {
  const d = await start(states, 2), { A: a, B: b } = d;
  try {
    await teleport(d, b, ...LOW, 8, 8);
    await teleport(d, a, ...LOW, 6, 7);
    const na = a.logs.length;
    const up = await ride(d, a, HIGH), taken = !at(await pos(b), LOW);
    t.check('(3) side by side, A rides up and B stays, free', up >= 0 && !taken && (await ready(b)) && (await varGet(b, CAR)) === 0, `${await where(d)}; A: ${said(a, na)}`);
    await teleport(d, b, ...LOW, 6, 8);
    await d.walk(b, 'UP', 1);
    const both = await ride(d, b, HIGH);
    t.check('(3) B rides after A', both >= 0 && at(await pos(a), HIGH) && (await ready(a)), await where(d));
  } finally { await d.close(); }
}

export default async function (t, states) {
  await gym(t, states);
  await chimney(t, states);
  await beside(t, states);
}
