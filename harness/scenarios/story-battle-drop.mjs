// SPDX-License-Identifier: GPL-3.0-or-later

// story-battle-drop: a story scene started by a trigger tile, with a trainer battle in it. Emerald: the Aqua grunt of Petalburg Woods.
// FireRed, LeafGreen, Radical Red: the rival north of Cerulean. Radical Red's own: Viridian Forest, where two people walk in. FireRed,
// LeafGreen: the rival of the S.S. Anne, whom each player fights alone inside the shared scene.
// B's line falls in the battle, (1) for an instant, (2) for about 4 s, (3) for 18 s, and (4) B leaves the room for good. The scene's
// people had come to the players before the battle and its var is still unset, so the scene must be there again, whole: everybody where
// they stood before it and A off its tile, so that walking on starts it; the battle is won and the var is set in both games (4: in A's,
// alone, once A has left the room too). (5) With two stories apart the battle goes on alone.
// Invented memory setup: one level 50 Tauros each (every badge that makes it obey), the scene not seen yet, both warped below its tile.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld, givePokemon, setFlag, setVar, varGet, warpVia } from '../lib/game.mjs';
import { FAMILY, HACK, PLACE } from '../lib/addr.mjs';
import { clearFlag } from './starters-in-parallel.mjs';
import { SCENES as RIVALS, TAUROS, L50, free, key, shared } from './shared-scene-after-battle.mjs';
import { pairState } from './first-rival-battle.mjs';

export const unlocked = true;
export const title = 'the line falls in the battle of a story scene: the scene is there again, whole, for both and for the one left alone';

const SCENES = {
  emerald: [{ where: 'Petalburg Woods', group: 24, map: 11, a: [27, 24], b: [27, 25], var: 0x98 }],
  frlg: [RIVALS.frlg, HACK ? { where: 'Viridian Forest', group: 1, map: 0, a: [40, 53], b: [40, 54], var: 0x13 }
    : { where: 'S.S. Anne', group: 1, map: 6, a: [30, 7], b: [31, 8], var: 0x5B, alone: true,
        setup: (e, seat) => setVar(e, 0x31, seat) }], // two starters: the rival has another team for each, so another trainer
}[FAMILY] ?? [];
const BADGES = FAMILY === 'frlg' ? [...Array(8).keys()].map((k) => 0x820 + k) : []; // without them the Tauros loafs around and loses alone
const str = (e, x) => e.lua(`return tostring(${x})`);
const present = async (d) => (await str(d.A, 'coop.client.partner_present and coop.client.synced')) === 'true'
  && (await str(d.B, 'coop.client.partner_present and coop.client.synced')) === 'true';
const tap = async (d, es, k, after = 14) => { for (const e of es) await e.keys(KEY[k]); await d.step(4); for (const e of es) await e.keys(0); await d.step(after); };
// the people of the map as the game holds them: number, tile (this mod's own copies, 240 and up, left out)
const people = (e) => e.lua(`local s, out = coop.client.save, {}
  for _, o in ipairs(coop.client:_objects()) do if o.local_id < 240 then out[#out + 1] = o.local_id .. "@" .. o.x .. "," .. o.y end end
  table.sort(out); return table.concat(out, " ")`);
const story = (e, from) => e.logs.slice(from).filter((l) => /lock-step|back to before|trainer battle|pair battle/.test(l)).join(' | ').slice(0, 1500);

async function walks(d, e) {
  const p0 = await pos(e);
  for (const dir of ['DOWN', 'LEFT', 'RIGHT', 'UP']) {
    const p = await d.walk(e, dir, 1);
    if (p.x !== p0.x || p.y !== p0.y) return true;
  }
  return false;
}

// presses A on whoever is at a box or in a battle until stop() is true; the rounds it took, or -1
async function press(d, es, stop, max = 1500) {
  for (let n = 0; n < max; n++) {
    if (await stop()) return n;
    const now = [];
    for (const e of es) if (!(await inOverworld(e)) || (await key(e)) !== '' || !(await free(e))) now.push(e);
    await tap(d, now, 'A');
  }
  return -1;
}

// the people the scene moved stand where they stood before it (one out of sight is not in the list, and one it brought is gone again)
function asBefore(before, moved, now) {
  const at = (s) => new Map(s.split(' ').filter(Boolean).map((x) => x.split('@')));
  const [b, m, n] = [at(before), at(moved), at(now)], went = [...m.keys()].filter((id) => m.get(id) !== b.get(id));
  return went.length > 0 && went.every((id) => !n.has(id) || n.get(id) === b.get(id));
}

async function run(t, states, S, label, { outage = 0, leave = false }) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    for (const e of d.all) {
      await givePokemon(e, { species: TAUROS, level: 50, hp: 200, stat: 300, moves: [[33, 35]], exp: L50 });
      for (const f of BADGES) await setFlag(e, f);
      if (S.setup) await S.setup(e, e === d.A ? 0 : 1);
      if (S.hide) await clearFlag(e, S.hide);
      await setVar(e, S.var, 0);
      if (PLACE.moneyRoom) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
    }
    await warpVia(d.B, S.group, S.map, ...S.b, { adv: (n) => d.step(n) });
    await warpVia(d.A, S.group, S.map, ...S.a, { adv: (n) => d.step(n) });
    await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 900 }); // Radical Red shows a picture of the place first
    await d.step(30);
    const before = [await people(d.A), await people(d.B)], from = [d.A.logs.length, d.B.logs.length];
    await d.walk(d.A, 'UP', 1);
    if ((await pos(d.A)).y === S.a[1] && (await free(d.A))) await d.walk(d.A, 'UP', 1); // it only turned
    const fights = async (e) => (S.alone ? !(await inOverworld(e)) && (await pairState(e)) === 'nil' : (await pairState(e)) === 'battle');
    const inBattle = async () => (await fights(d.A)) && (await fights(d.B));
    const began = await press(d, d.all, inBattle, 400);
    await d.step(400);
    t.check(`(${label}) the trigger starts the scene and its trainer is fought${S.alone ? ' by each alone' : ' as a pair'}`, began >= 0 && !(await inOverworld(d.A)) && !(await inOverworld(d.B)),
      `A ${story(d.A, from[0])}; ${await d.diag()}`);
    const moved = [await people(d.A), await people(d.B)];

    const cutAt = d.A.frame, left = [d.A];
    if (leave) await d.B.lua('coop.client:leave()');
    else if (outage) { d.net.down(d.B); await d.step(outage); d.net.up(d.B); } else d.net.cut(d.B);
    const settled = async (e) => (await pairState(e)) === 'nil' && (await inOverworld(e)) && (await free(e)) && (await str(e, 'coop.client.rbf or coop.client.rb_msg')) === 'nil';
    if (!leave) left.push(d.B);
    let calm = 0; // both back together and free, for two seconds on end
    await press(d, left, async () => {
      let ok = leave || await present(d);
      for (const e of left) ok = ok && await settled(e);
      calm = ok ? calm + 1 : 0;
      return calm > 6;
    }, 300);
    let ok = true;
    for (const e of left) ok = ok && await settled(e);
    const now = [await people(d.A), await people(d.B)];
    t.check(`(${label}) after the cut ${leave ? 'A is' : 'both are'} free in the world`, ok, `${d.A.frame - cutAt} frames; ${await d.diag()}`);
    t.check(`(${label}) the scene's people stand where they stood before it`, asBefore(before[0], moved[0], now[0]) && (leave || asBefore(before[0], moved[0], now[1])),
      `A before ${before[0]} | in the battle ${moved[0]} | now ${now[0]}; B now ${now[1]}`);
    t.check(`(${label}) the scene is still to be played`, (await varGet(d.A, S.var)) === 0 && (leave || (await varGet(d.B, S.var)) === 0),
      `var A ${await varGet(d.A, S.var)} B ${await varGet(d.B, S.var)}`);

    // walked on; the one left alone has left the room too (in it the story waits for the partner)
    if (leave) { await d.A.lua('coop.client:leave()'); await d.step(60); }
    const again = [d.A.logs.length, d.B.logs.length], stood = `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`;
    for (let k = 0; k < 2 && (await free(d.A)); k++) await d.walk(d.A, 'UP', 1); // twice: the first may only turn
    const starts = await d.until(async () => !(await free(d.A)) && (leave || !(await free(d.B))), { max: 300 });
    t.check(`(${label}) walking on starts it again`, starts >= 0, `${stood}; then A ${posStr(await pos(d.A))}; ${story(d.A, again[0])}`);
    let quiet = 0;
    if (starts >= 0) await press(d, left, async () => {
      let done = true;
      for (const e of left) done = done && (await free(e)) && (await inOverworld(e)) && (await varGet(e, S.var)) !== 0;
      quiet = done ? quiet + 1 : 0;
      return quiet > 4;
    });
    await d.step(120);
    const st = [await varGet(d.A, S.var), await varGet(d.B, S.var)], same = leave || (await shared(d.A)) === (await shared(d.B));
    t.check(`(${label}) the battle is won and the scene is over in ${leave ? "A's game" : 'both games'}`, st[0] !== 0 && (leave || st[0] === st[1]) && same && quiet > 4,
      `var A ${st[0]} B ${st[1]}; shared story equal ${same}; A ${story(d.A, again[0])}`);
    const w = [];
    for (const e of left) w.push(await walks(d, e));
    t.check(`(${label}) nobody is locked`, w.every(Boolean), `walk ${w}`);
  } finally { await d.close(); }
}

// Two stories apart ("individual"): the scene runs in A's game only, with B beside it, and its trainer is fought as a pair all the same.
// B's line falls: A's scene goes on with the game's own battle, alone, to its end; B is let go.
async function runApart(t, states, S) {
  const label = `${S.where}, stories apart`;
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    for (const e of d.all) {
      await givePokemon(e, { species: TAUROS, level: 50, hp: 200, stat: 300, moves: [[33, 35]], exp: L50 });
      for (const f of BADGES) await setFlag(e, f);
      if (S.setup) await S.setup(e, e === d.A ? 0 : 1);
      if (S.hide) await clearFlag(e, S.hide);
      await setVar(e, S.var, 0);
    }
    await d.A.lua('coop.client:set_rule("free_mode", true)');
    await d.until(async () => (await str(d.A, 'coop.client.free')) === 'true' && (await str(d.B, 'coop.client.free')) === 'true', { max: 300 });
    await warpVia(d.B, S.group, S.map, ...S.b, { adv: (n) => d.step(n) });
    await warpVia(d.A, S.group, S.map, ...S.a, { adv: (n) => d.step(n) });
    await d.until(async () => (await free(d.A)) && (await free(d.B)), { max: 900 });
    await d.step(60);
    const from = d.A.logs.length;
    await d.walk(d.A, 'UP', 1);
    if ((await pos(d.A)).y === S.a[1] && (await free(d.A))) await d.walk(d.A, 'UP', 1);
    const began = await press(d, [d.A], async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', 400);
    await d.step(400);
    t.check(`(${label}) the scene's trainer is fought as a pair`, began >= 0 && !(await inOverworld(d.A)) && !(await inOverworld(d.B)), `A ${story(d.A, from)}; ${await d.diag()}`);
    d.net.cut(d.B);
    let calm = 0;
    await press(d, d.all, async () => {
      const ok = (await present(d)) && (await free(d.A)) && (await free(d.B)) && (await inOverworld(d.A)) && (await inOverworld(d.B));
      calm = ok ? calm + 1 : 0;
      return calm > 6;
    });
    const st = [await varGet(d.A, S.var), await varGet(d.B, S.var)];
    t.check(`(${label}) the scene goes on with A alone in the battle, to its end; B's own is still to come`, calm > 6 && st[0] !== 0 && st[1] === 0,
      `var A ${st[0]} B ${st[1]}; A ${story(d.A, from)}`);
    const w = [await walks(d, d.A), await walks(d, d.B)];
    t.check(`(${label}) nobody is locked`, w.every(Boolean), `walk ${w}; ${await d.diag()}`);
  } finally { await d.close(); }
}

export default async function (t, states) {
  if (!SCENES.length || PLACE.rivalWhy) { t.note(`this scene does not exist on this game: ${PLACE.rivalWhy ?? FAMILY}`); return; }
  const only = process.env.DROP_CASE?.split(','), at = process.env.DROP_SCENE; // the number of one scene, from 1
  const cases = [['an instant', {}], ['4 s', { outage: 240 }], ['18 s', { outage: 1080 }], ['B leaves', { leave: true }]];
  for (const [n, S] of SCENES.entries()) {
    if (at && at !== String(n + 1)) continue;
    for (const [i, [label, o]] of cases.entries()) if (!only || only.includes(String(i + 1))) if (!S.alone || i >= 2) await run(t, states, S, `${S.where}, ${label}`, o);
    if (!S.alone && (!only || only.includes('5'))) await runApart(t, states, S);
  }
}
