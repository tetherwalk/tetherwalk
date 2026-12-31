// SPDX-License-Identifier: GPL-3.0-or-later

// briney-boat-between-players: Emerald, story mode "together", the players parted by the sea before Surf. A last healed in Petalburg,
// loses a wild battle in Granite Cave and wakes there, and B, who healed in Dewford, stays on the other shore. Aboard the S.S. Tidal the
// trainers are battled by the two: when the partner's Pokemon win, the one whose whole team fainted wakes ashore alone.
//   (1) A asks Mr. Briney in his house on Route 104: the boat takes A alone to Dewford, where he then stands for both.
//   (2) B loses there too, which brings the boat back to Dewford, and asks him: the boat takes B alone to the house, where he then stands for both.
//   (3) what must stay shut: the first sailing of all is a story moment, so A alone does not sail while B is over the sea.
//   (4) both in Dewford: one asks and both sail together, as ever.
//   (5) S.S. Tidal's first crossing: B, left aboard, rests in the bed and lands in Lilycove; (6) A, ashore, takes the ferry.
// By keys alone from the setup on, but for the walks inside one shore (teleports). Invented setup: the story vars, the teleports, and
// aboard A's team put at 0 HP after the battle (league-whiteout-restart plays such a battle).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A as SYM, inOverworld, setVar, varGet, setFlag, clearFlag, flag, pos, posStr, givePokemon } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { faintAll, settle as fainted } from './all-fainted-no-battle.mjs';
import { luaErrors } from '../lib/invariants.mjs';
import { PLACE, FAMILY } from '../lib/addr.mjs';

export const title = 'together: two players parted by Mr. Briney\'s boat or by the S.S. Tidal can always reach each other';
export const skip = () => (FAMILY === 'emerald' && !PLACE.sharedScene && !PLACE.opening ? undefined : 'Emerald only: Mr. Briney\'s boat');

const HOUSE = [17, 0], DEWFORD = [0, 11], CAVE = [24, 7], PETALBURG = [0, 0], SLATEPORT = [0, 1];
const CORRIDOR = [25, 41], ROOMS = [25, 43], HARBOR_S = [9, 9], HARBOR_L = [13, 10];
const BOARD = 0x8E, LOCATION = 0x96, RUSTBORO = 0x5A, ROUTE104 = 0x63, TIDAL = 0xB4, SCOTT = 0xD4; // vars (- 0x4000)
const INTRO = 0x93, POKENAV = 0xBC, HOUSE_BRINEY = 0x2E3, DEWFORD_BRINEY = 0x2E4, DEWFORD_BOAT = 0x2E7;
const AT_DEWFORD = [INTRO, POKENAV, 0x132, 0x2CF, 0x32E, 0x2E2, HOUSE_BRINEY, 0x2E5, 0x2E6, 0x2E8, 0x371]; // sailed once: the boat is in Dewford
const WEAK = { hp: 1, moves: [[45, 40], [45, 40]] };
const LAST_HEAL = 0x1C; // SaveBlock1.lastHealLocation: { s8 group, s8 map, s8 warpId, pad, s16 x, s16 y }
const at = (p, [g, m]) => p?.group === g && p.map === m;
const ready = async (e) => (await inOverworld(e)) && (await e.r8(SYM.sLockFieldControls)) === 0 && (await e.r8(SYM.sGlobalScriptContextStatus)) === 2;
const where = async (d) => (await Promise.all(d.all.map(async (e) => `${e.name} ${posStr(await pos(e))} board ${await varGet(e, BOARD)} tidal ${await varGet(e, TIDAL)} hides ${
  Number(await flag(e, HOUSE_BRINEY))}${Number(await flag(e, DEWFORD_BRINEY))} ${(await ready(e)) ? 'free' : 'busy'}`))).join('; ');
const said = (e, n) => e.logs.slice(n).filter((l) => !/coop-(status|part)|coop-settings/.test(l)).slice(-4).join(' | ').slice(0, 500);

async function press(d, e, key, frames = 40) { await e.keys(key); await d.step(frames); await e.keys(0); await d.step(60); }
const settle = (d, es = d.all) => d.until(async () => { for (const e of es) if (!(await ready(e))) return false; return true; }, { max: 1200 });

/** Talks to whoever e has in front, and answers with A (`up`: the cursor to the first choice before each) until done() and e is free. */
async function ask(d, e, key, done, { max = 6000, up = 0 } = {}) {
  await press(d, e, key, 6);
  return d.until(async () => {
    const there = await done(); // from then on B: it ends what is being said and talks to nobody
    if (there && (await ready(e))) return true;
    for (let i = 0; i < up && !there; i++) { await e.keys(KEY.UP); await d.step(4); await e.keys(0); await d.step(6); }
    await e.keys(there ? KEY.B : KEY.A); await d.step(6); await e.keys(0); await d.step(10);
    return false;
  }, { max });
}

async function tapAll(d, key) {
  for (const e of d.all) await e.keys(key);
  await d.step(6);
  for (const e of d.all) await e.keys(0);
  await d.step(10);
}

async function healAt(e, [g, m], x, y) {
  const p = (await e.r32(SYM.gSaveBlock1Ptr)) + LAST_HEAL;
  await e.w8(p, g); await e.w8(p + 1, m); await e.w8(p + 2, 0xFF); await e.w16(p + 4, x); await e.w16(p + 6, y);
}

/** e's only Pokémon, at 1 HP and with nothing but Growl, meets a wild one in Granite Cave, faints, and e wakes in `home`. */
async function loseInTheCave(t, d, e, tag, home = PETALBURG) {
  await givePokemon(e, WEAK);
  await teleport(d, e, ...CAVE, 24, 7);
  const n = e.logs.length;
  let i = 0;
  const woke = await d.until(async () => {
    if (at(await pos(e), home)) return ready(e);
    if (at(await pos(e), CAVE) && (await ready(e))) { await d.walk(e, i++ % 2 ? 'LEFT' : 'RIGHT', 3); return false; }
    await e.keys(KEY.A); await d.step(6); await e.keys(0); await d.step(10);
    return false;
  }, { max: 20000 });
  t.check(`${tag} setup: ${e.name} loses a wild battle and wakes ${home === PETALBURG ? 'in Petalburg' : 'in Dewford'}`, woke >= 0, `${await where(d)}; ${e.name}: ${said(e, n)}`);
  await settle(d);
  return woke >= 0;
}

async function start(states, sailed = true) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  await d.connect();
  for (const e of d.all) {
    await givePokemon(e, WEAK);
    if (sailed) {
      for (const f of AT_DEWFORD) await setFlag(e, f);
      for (const f of [DEWFORD_BRINEY, DEWFORD_BOAT]) await clearFlag(e, f);
      await setVar(e, RUSTBORO, 8); await setVar(e, ROUTE104, 2); await setVar(e, BOARD, 0);
    }
  }
  await d.step(120);
  return d;
}

/** Both sailed to Dewford; B healed there, A last healed in Petalburg and has just lost in the gym. */
async function parted(t, states, tag) {
  const d = await start(states);
  await setVar(d.A, LOCATION, 1); await setVar(d.B, LOCATION, 2);
  await healAt(d.A, PETALBURG, 20, 17); await healAt(d.B, DEWFORD, 2, 11);
  await teleport(d, d.B, ...DEWFORD, 12, 10);
  return { d, ok: await loseInTheCave(t, d, d.A, tag) };
}

async function fromTheHouse(t, states) {
  const { d, ok } = await parted(t, states, '(1)'), { A: a, B: b } = d;
  try {
    if (!ok) return;
    await teleport(d, a, ...HOUSE, 5, 4);
    const na = a.logs.length, nb = b.logs.length;
    const over = await ask(d, a, KEY.UP, async () => at(await pos(a), DEWFORD) && (await varGet(a, BOARD)) === 0);
    t.check('(1) Mr. Briney takes A alone to Dewford', over >= 0, `${await where(d)}; A: ${said(a, na)}; B: ${said(b, nb)}`);
    if (over < 0) return;
    await d.step(120);
    const here = [];
    for (const e of d.all) here.push(!(await flag(e, DEWFORD_BRINEY)) && !(await flag(e, DEWFORD_BOAT)) && (await flag(e, HOUSE_BRINEY)));
    t.check('(1) he and the boat are in Dewford for both, and B is free there', here.every(Boolean) && at(await pos(b), DEWFORD) && (await ready(b)), await where(d));
    const errs = [...luaErrors(a), ...luaErrors(b)];
    t.check('(1) no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}

async function fromDewford(t, states) {
  const { d, ok } = await parted(t, states, '(2)'), { A: a, B: b } = d;
  try {
    if (!ok || !(await loseInTheCave(t, d, b, '(2)', DEWFORD))) return;
    await teleport(d, b, ...DEWFORD, 12, 10);
    const nb = b.logs.length;
    t.check('(2) setup: the boat came back to Dewford with B', !(await flag(a, DEWFORD_BRINEY)) && !(await flag(b, DEWFORD_BRINEY)), await where(d));
    const over = await ask(d, b, KEY.UP, async () => at(await pos(b), HOUSE)); // the var stays at 2 until the next sailing, as in one player
    t.check('(2) Mr. Briney takes B alone back to his house', over >= 0, `${await where(d)}; B: ${said(b, nb)}`);
    if (over < 0) return;
    await d.step(120);
    const here = [];
    for (const e of d.all) here.push(!(await flag(e, HOUSE_BRINEY)) && (await flag(e, DEWFORD_BRINEY)));
    t.check('(2) he is in his house for both, and A is free', here.every(Boolean) && (await ready(a)), await where(d));
    // both on this shore again: the way back is one crossing for the two
    await teleport(d, a, ...HOUSE, 4, 5);
    await teleport(d, b, ...HOUSE, 5, 4);
    const both = await d.until(async () => {
      if (at(await pos(a), DEWFORD) && at(await pos(b), DEWFORD) && (await varGet(b, BOARD)) === 0) {
        if ((await ready(a)) && (await ready(b))) return true;
        await tapAll(d, KEY.B);
        return false;
      }
      if (at(await pos(b), HOUSE) && (await ready(b))) { await b.keys(KEY.UP); await d.step(4); await b.keys(0); await d.step(10); }
      await tapAll(d, KEY.A);
      return false;
    }, { max: 9000 });
    t.check('(4) both in the house: one asks and both sail to Dewford', both >= 0, `${await where(d)}; B: ${said(b, nb)}`);
  } finally { await d.close(); }
}

async function firstSailing(t, states) {
  const d = await start(states, false), { A: a, B: b } = d;
  try {
    for (const e of d.all) {
      await setFlag(e, POKENAV); await clearFlag(e, INTRO); await clearFlag(e, HOUSE_BRINEY); await clearFlag(e, 0x371);
      await setVar(e, RUSTBORO, 7);
    }
    await teleport(d, b, ...DEWFORD, 12, 12);
    await teleport(d, a, ...HOUSE, 5, 4);
    await ask(d, a, KEY.UP, async () => !at(await pos(a), HOUSE), { max: 1500 });
    t.check('(3) the first sailing waits for B: A alone does not leave', at(await pos(a), HOUSE) && !(await flag(a, INTRO)) && !(await flag(b, INTRO)), await where(d));
  } finally { await d.close(); }
}

/** Both aboard the S.S. Tidal, halfway to Lilycove for the first time; A's team faints and A wakes in Slateport. */
async function aboard(t, states, tag) {
  const d = await start(states);
  for (const e of d.all) {
    await setVar(e, SCOTT, 1); await setVar(e, TIDAL, 3); // halfway to Lilycove
    await healAt(e, SLATEPORT, 19, 20);
  }
  await d.step(60);
  await teleport(d, d.B, ...CORRIDOR, 7, 10);
  await teleport(d, d.A, ...ROOMS, 5, 7);
  for (const e of d.all) for (const f of [0x864, 0x1D0]) await setFlag(e, f); // FLAG_SYS_GAME_CLEAR, FLAG_MET_SCOTT_ON_SS_TIDAL
  await faintAll(d.A);
  const n = d.A.logs.length;
  await fainted(d, d.A);
  const ok = at(await pos(d.A), SLATEPORT) && at(await pos(d.B), CORRIDOR);
  t.check(`${tag} setup: A's team fainted and A wakes in Slateport, B still aboard`, ok, `${await where(d)}; A: ${said(d.A, n)}`);
  return { d, ok };
}

async function leftAboard(t, states) {
  const { d, ok } = await aboard(t, states, '(5)'), { B: b } = d;
  try {
    if (!ok) return;
    await teleport(d, b, ...ROOMS, 14, 11);
    let nb = b.logs.length;
    const rest = await ask(d, b, KEY.RIGHT, async () => (await varGet(b, TIDAL)) === 4, { max: 3000 });
    t.check('(5) B rests in the bed and the ship reaches Lilycove', rest >= 0, `${await where(d)}; B: ${said(b, nb)}`);
    if (rest < 0) return;
    await teleport(d, b, ...CORRIDOR, 2, 11);
    nb = b.logs.length;
    const out = await ask(d, b, KEY.LEFT, async () => at(await pos(b), HARBOR_L), { max: 3000 });
    t.check('(5) B lands in Lilycove', out >= 0, `${await where(d)}; B: ${said(b, nb)}`);
  } finally { await d.close(); }
}

async function leftAshore(t, states) {
  const { d, ok } = await aboard(t, states, '(6)'), { A: a, B: b } = d;
  try {
    if (!ok) return;
    await teleport(d, a, ...HARBOR_S, 8, 11);
    const na = a.logs.length;
    const over = await ask(d, a, KEY.UP, async () => at(await pos(a), CORRIDOR), { max: 5000, up: 2 });
    const free = await d.until(async () => ((await ready(a)) && (await ready(b))) || (await tapAll(d, KEY.B), false), { max: 1500 });
    t.check('(6) the ferry takes A aboard, beside B', over >= 0 && free >= 0 && at(await pos(b), CORRIDOR), `${await where(d)}; A: ${said(a, na)}`);
    const errs = [...luaErrors(a), ...luaErrors(b)];
    t.check('(6) no Lua error', errs.length === 0, errs.slice(0, 2).join(' | '));
  } finally { await d.close(); }
}

export default async function (t, states) {
  const only = process.env.COOP_BRINEY?.split(',').map(Number); // some cases alone, by their place here
  for (const [i, c] of [fromTheHouse, fromDewford, firstSailing, leftAboard, leftAshore].entries()) if (!only || only.includes(i + 1)) await c(t, states);
}
