// SPDX-License-Identifier: GPL-3.0-or-later

// together-frame-scene-apart: a map's own scene (its ON_FRAME table) that comes due while the players of story mode "together" are apart.
// Rusturf Tunnel: A smashes the rock between Wanda and her boyfriend (Rock Smash, a real talk to the rock) while B stands at the west
// end. The game starts the scene on every frame from then on; held for the partner, it must cost nobody the controls: both walk and open
// the start menu, A may walk away from the rock, and once they meet the scene plays for both, from the tile where it came due.
// Invented setup: A's Pokémon, the badge, the tunnel's earlier story (Peeko's rescue done) and the teleports.
// FireRed and Radical Red: the S.S. Anne's dock (the ship leaves, both are walked out and taken to Vermilion City, whose own scene follows).
// There both also save from the start menu while the scene waits, reset and continue: it still waits, and still plays once they meet.
// Invented setup: the scene's var and the teleports.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, inOverworld, giveOwn, setFlag, setVar, varGet, flag, bagCount, pos, posStr } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { REC } from '../lib/addr.mjs';
import { joint, saveFromMenu, synced } from './joint-save.mjs';

export const title = 'together: a scene the map starts by itself waits for the partner and leaves both the controls, then plays for both';
export const skip = () => (['bpee', 'bpre', 'rr41'].includes(REC.id) ? undefined : `the maps, vars and flags are Emerald, FireRed (USA) and Radical Red's; the active ROM is ${REC.id}`);

const TUNNEL = [24, 4], STATE = 0x9A;
const BADGE3 = 0x869, ROCK_SMASH = 249, HM_STRENGTH = 342;
const PAST = [0x36E, 0x36F, 0x370]; // the grunt, Briney and Peeko are gone
const OPENED = 0xC7, BOYFRIEND = 0x327, WANDA = 0x3D7;

const lock = (e) => e.r8(A.sLockFieldControls);
const status = (e) => e.r8(A.sGlobalScriptContextStatus);
const same = (p, q) => p.x === q.x && p.y === q.y;
async function tap(d, e, key, after = 20) { await e.keys(key); await d.step(4); await e.keys(0); await d.step(after); }

// may this player walk (there and back) and open the start menu?
async function controls(d, e, there, back) {
  const p0 = await pos(e);
  await d.walk(e, there); const p1 = await pos(e);
  await d.walk(e, back); const p2 = await pos(e);
  await d.until(async () => (await e.r8(A.gPlayerAvatar + 3)) !== 1, { max: 32 }); // the game reads START only between steps
  await tap(d, e, KEY.START, 30);
  const menu = (await lock(e)) !== 0 && (await inOverworld(e));
  await tap(d, e, KEY.B, 30);
  const closed = (await lock(e)) === 0;
  return { ok: !same(p0, p1) && !same(p1, p2) && menu && closed, why: `${posStr(p0)} -> ${posStr(p1)} -> ${posStr(p2)}, menu ${menu}, closed ${closed}` };
}

const DOCK = [1, 4], CITY = { group: 3, map: 5 }, SHIP = 0x7E; // VAR_MAP_SCENE_VERMILION_CITY: 1 the ship leaves, 2 the city's scene, 3 over
const inCity = (p) => p?.group === CITY.group && p.map === CITY.map;

async function dock(t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  try {
    await d.connect();
    await teleport(d, b, ...DOCK, 25, 8);
    await teleport(d, a, ...DOCK, 32, 12);
    await setVar(a, SHIP, 1);
    await d.until(async () => (await varGet(b, SHIP)) === 1, { max: 300 });
    await d.step(300);
    const waits = async (what) => {
      t.check(`${what}: the scene is due in both games and has played for nobody`, (await varGet(a, SHIP)) === 1 && (await varGet(b, SHIP)) === 1
        && (await pos(a)).map === DOCK[1] && (await pos(b)).map === DOCK[1], `A ${posStr(await pos(a))}, B ${posStr(await pos(b))}`);
      const ca = await controls(d, a, 'DOWN', 'UP'), cb = await controls(d, b, 'LEFT', 'RIGHT');
      t.check(`${what}: both walk and open the start menu`, ca.ok && cb.ok, `A ${ca.why}; B ${cb.why}`);
      return ca.ok && cb.ok;
    };
    if (!(await waits('apart'))) return;
    const saved = await saveFromMenu(d, a);
    t.check('they save together with the scene waiting', saved.frames >= 0 && (await joint(a)) === (await joint(b)), `${JSON.stringify(saved)}, joint save ${await joint(a)} and ${await joint(b)}`);
    if (!(await waits('after the save'))) return;
    for (const e of d.all) await e.reset();
    await d.step(600);
    const ready = async (e) => (await inOverworld(e)) && (await lock(e)) === 0 && (await status(e)) === 2;
    let back = false;
    for (let i = 0; i < 80 && !back; i++) {
      for (const e of d.all) if (!(await ready(e))) await e.keys(KEY.A);
      await d.step(6);
      for (const e of d.all) await e.keys(0);
      await d.step(114);
      back = (await ready(a)) && (await ready(b)) && (await synced(d));
    }
    t.check('both reset and continue', back, `A ${posStr(await pos(a))}, B ${posStr(await pos(b))}`);
    await d.step(300);
    if (!(await waits('after the reset'))) return;
    const la = a.logs.length;
    await d.walk(b, 'RIGHT', 4);
    const over = await d.until(async () => {
      await tap(d, a, KEY.A, 6); await tap(d, b, KEY.A, 6);
      return (await varGet(a, SHIP)) === 3 && (await varGet(b, SHIP)) === 3 && (await ready(a)) && (await ready(b));
    }, { max: 3600 });
    const [pa, pb] = [await pos(a), await pos(b)];
    t.check('once they meet the ship leaves for both, and both end in Vermilion City', over >= 0 && inCity(pa) && inCity(pb),
      `A ${posStr(pa)} var ${await varGet(a, SHIP)}, B ${posStr(pb)} var ${await varGet(b, SHIP)}; ${a.logs.slice(la).filter((l) => /lock-step/.test(l)).slice(0, 6).join(' | ')}`);
    t.check('it ran from the tile of A, whose game it came due in', !a.logs.slice(la).some((l) => /to the partner's tile first/.test(l)));
    await d.walk(a, 'UP', 4); // both ended on one tile, beside the ticket guard's
    const ea = await controls(d, a, 'LEFT', 'RIGHT');
    await d.walk(b, 'UP', 2);
    const eb = await controls(d, b, 'LEFT', 'RIGHT');
    t.check('and both are free afterwards', ea.ok && eb.ok, `A ${ea.why}; B ${eb.why}`);
  } finally {
    await d.close();
  }
}

export default async function (t, states) {
  if (REC.id !== 'bpee') return dock(t, states);
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  const { A: a, B: b } = d;
  try {
    await d.connect();
    await giveOwn(a, { level: 60, exp: 250000, hp: 200, stat: 200, moves: [[ROCK_SMASH, 15]] });
    for (const e of d.all) { await setFlag(e, BADGE3); await setVar(e, STATE, 3); for (const f of PAST) await setFlag(e, f); }
    await teleport(d, b, ...TUNNEL, 10, 5);
    await teleport(d, a, ...TUNNEL, 22, 4);
    await d.step(60);
    t.check('setup: both in the tunnel, 13 tiles apart, the way still closed', (await varGet(a, STATE)) === 3 && (await varGet(b, STATE)) === 3
      && (await pos(b)).x === 10, `A ${posStr(await pos(a))}, B ${posStr(await pos(b))}`);

    await d.walk(a, 'RIGHT'); // onto the tile whose trigger tells the scene where the player stands
    await tap(d, a, KEY.RIGHT);
    for (let i = 0; i < 60 && (await varGet(a, STATE)) === 3; i++) await tap(d, a, KEY.A);
    const from = await pos(a);
    await d.until(async () => (await varGet(b, STATE)) >= 4, { max: 300 });
    await d.step(200);
    t.check('A smashed the rock: the scene is due in both games', (await varGet(a, STATE)) >= 4 && (await varGet(b, STATE)) >= 4,
      `state A ${await varGet(a, STATE)}, B ${await varGet(b, STATE)}; A ${posStr(from)}`);
    t.check('apart, the scene has not played for anybody', (await flag(a, OPENED)) === 0 && (await flag(b, OPENED)) === 0);

    const ca = await controls(d, a, 'LEFT', 'RIGHT'), cb = await controls(d, b, 'RIGHT', 'LEFT');
    t.check('A, held by the scene, walks and opens the start menu', ca.ok, ca.why);
    t.check('B, held by the scene too, walks and opens the start menu', cb.ok, cb.why);
    if (!ca.ok || !cb.ok) return;

    for (let i = 0; i < 8 && (await pos(a)).x > from.x - 4; i++) await d.walk(a, 'LEFT');
    const away = await pos(a);
    t.check('A walks away from the rock', away.x === from.x - 4, posStr(away));
    t.check('still nothing has played', (await flag(a, OPENED)) === 0 && (await flag(b, OPENED)) === 0);
    const la = a.logs.length, lb = b.logs.length;
    await d.walk(b, 'RIGHT', 4); // 14: five tiles from A
    let twoRan = false;
    const over = await d.until(async () => {
      if ((await status(a)) !== 2 && (await status(b)) !== 2 && (await lock(a)) !== 0 && (await lock(b)) !== 0) twoRan = true;
      await tap(d, a, KEY.A, 6); await tap(d, b, KEY.A, 6);
      return (await flag(a, OPENED)) === 1 && (await flag(b, OPENED)) === 1 && (await lock(a)) === 0 && (await lock(b)) === 0;
    }, { max: 1800 });
    await d.step(200);
    const said = (e, n) => e.logs.slice(n).filter((l) => /lock-step|scene/.test(l)).slice(0, 8).join(' | ');
    t.check('once they meet the scene plays for both and opens the tunnel', over >= 0 && twoRan, `A: ${said(a, la)}; B: ${said(b, lb)}`);
    for (const [n, e] of [['A', a], ['B', b]]) {
      t.check(`${n}: Wanda and her boyfriend are gone, HM04 is in the bag, the state is the finished one`, (await flag(e, BOYFRIEND)) === 1
        && (await flag(e, WANDA)) === 1 && (await bagCount(e, HM_STRENGTH)) === 1 && (await varGet(e, STATE)) === 6,
        `state ${await varGet(e, STATE)}, HM04 ${await bagCount(e, HM_STRENGTH)}`);
    }
    const [pa, pb] = [await pos(a), await pos(b)];
    t.check('it ran from the tile where it came due: both stand beside the rock', Math.abs(pa.x - from.x) <= 1 && Math.abs(pb.x - from.x) <= 1
      && Math.abs(pa.y - from.y) <= 1 && Math.abs(pb.y - from.y) <= 1, `due at ${posStr(from)}; A ${posStr(pa)}, B ${posStr(pb)}`);
    for (let i = 0; i < 8 && (await pos(b)).x > from.x - 4; i++) await d.walk(b, 'LEFT'); // both ended on one tile
    await d.step(60);
    const ea = await controls(d, a, 'LEFT', 'RIGHT'), eb = await controls(d, b, 'LEFT', 'RIGHT');
    t.check('and both are free afterwards', ea.ok && eb.ok, `A ${ea.why}; B ${eb.why}`);
  } finally {
    await d.close();
  }
}
