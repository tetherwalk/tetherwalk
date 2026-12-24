// SPDX-License-Identifier: GPL-3.0-or-later

// shared-scene-after-battle: a shared story scene with a trainer battle in it and text after the battle, where one player's Pokémon
// gains a level (Emerald: the rival on Route 110; FireRed, LeafGreen: the rival north of Cerulean). With "both press" (the default)
// both players press each box, a moment apart: neither game may stay at a box the other has passed, both scripts end and both games
// hold the same story flags and vars.
// Invented memory setup (it does not exist in the game): one Tauros at level 50 per player, A's one experience point short of level
// 51 and B's at the start of level 50; the rival's scene not seen yet (its var 0, the rival not hidden) and the test warp below its
// trigger.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, MON, pos, posStr, inOverworld, givePokemon, setFlag, setVar, varGet, warpVia } from '../lib/game.mjs';
import { FAMILY, PLACE } from '../lib/addr.mjs';
import { clearFlag, FLAG, VAR } from './starters-in-parallel.mjs';
import { pairState } from './first-rival-battle.mjs';

export const unlocked = true;
export const title = 'shared scene with a trainer battle: the talk after it is both players\' when one Pokémon gained a level';

export const SCENES = {
  emerald: { where: 'Route 110', group: 0, map: 25, a: [34, 57], b: [33, 57], hide: 0x397, var: 0x69,
    setup: async (e) => { await setVar(e, VAR.STARTER, 2); await setFlag(e, FLAG.SETTLED); } },
  frlg: { where: 'Cerulean City', group: 3, map: 3, a: [23, 7], b: [22, 7], hide: 0x3C, var: 0x52,
    setup: async (e) => { await setVar(e, 0x31, 0); } },
};
export const TAUROS = 128, L50 = 156250, L51 = 165813; // the slow growth rate

export const free = async (x) => (await x.r8(A.sGlobalScriptContextStatus)) === 2 && (await x.r8(A.sLockFieldControls)) === 0;
// the wait the screen sync sees in this game (its key), or '' when the game waits for nothing
export const key = (e) => e.lua('local l = coop.client.screen.last; return l and l.ready and l.key or ""');
const level = async (e) => (await e.rr(A.gPlayerParty, MON.bytes))[MON.level];
export const shared = (e) => e.lua(`local c = coop.client; local pol = require("lib.flagpolicy")
  local f, v, out = c.save:flags_raw(), c.save:vars_raw(), {}
  for id = 0, pol.FLAGS_COUNT - 1 do if pol.flag(id) ~= 0 and (f:byte(id // 8 + 1) >> (id % 8)) & 1 == 1 then out[#out + 1] = id end end
  for i = 0, pol.VARS_COUNT - 1 do
    local x = v:byte(i * 2 + 1) | v:byte(i * 2 + 2) << 8
    if pol.var(i) and x ~= 0 then out[#out + 1] = "v" .. i .. "=" .. x end
  end
  return table.concat(out, ",")`);

export default async function (t, states) {
  const S = SCENES[FAMILY];
  if (!S || PLACE.rivalWhy) { t.note(`this scene does not exist on this game: ${PLACE.rivalWhy ?? FAMILY}`); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect(); await d.step(30);
    // the game's default; Duo.start gives the bench "either"
    await d.A.lua('coop.client:set_rule("dialogue", "both")'); await d.step(60);
    const strong = { species: TAUROS, level: 50, hp: 200, stat: 300, moves: [[33, 35]] };
    await givePokemon(d.A, { ...strong, exp: L51 - 1 });
    await givePokemon(d.B, { ...strong, exp: L50 });
    for (const e of [d.A, d.B]) {
      await S.setup(e); await clearFlag(e, S.hide); await setVar(e, S.var, 0);
      if (PLACE.moneyRoom) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
    }
    await warpVia(d.B, S.group, S.map, ...S.b, { adv: (n) => d.step(n) });
    await warpVia(d.A, S.group, S.map, ...S.a, { adv: (n) => d.step(n) });
    t.note(`invented setup: one level 50 Tauros each (A's one point short of 51), the rival's scene on ${S.where} not seen yet; A at (${S.a}) below the trigger, B at (${S.b})`);
    const fromA = d.A.logs.length, fromB = d.B.logs.length;
    await d.walk(d.A, 'UP', 1);
    // to the end of the battle: both press what is on screen until each game has been in the pair battle and is back on the field
    const games = [d.A, d.B], fought = [false, false], back = [false, false];
    for (let n = 0; n < 1500 && !(back[0] && back[1]); n++) {
      for (let i = 0; i < 2; i++) {
        const x = games[i], ow = await inOverworld(x);
        if ((await pairState(x)) === 'battle') fought[i] = true;
        back[i] = fought[i] && ow;
        if (!back[i] && (!ow || (await key(x)) !== '')) await x.keys(KEY.A);
      }
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    t.check('the trigger starts the scene in both games and the rival is fought as a pair', back[0] && back[1],
      `fought A ${fought[0]} B ${fought[1]}; A ${posStr(await pos(d.A))} ${d.A.logs.slice(fromA).filter((l) => /trainer battle|lock-step/.test(l)).join(' | ')}; B ${d.B.logs.slice(fromB).filter((l) => /lock-step/.test(l)).join(' | ')}`);
    // the talk after the battle: each box one player first, the other a moment later
    let boxes = 0, stuck = '';
    const at = [], pairOf = (e) => e.lua('return tostring(coop.client.pair.state) .. "/" .. tostring(coop.client.screen.together)');
    for (let i = 0; i < 40; i++) {
      const f = await d.until(async () => {
        const ka = await key(d.A);
        return (ka !== '' && ka === (await key(d.B))) || ((await free(d.A)) && (await free(d.B)));
      }, { max: 900 }); // movements and the item's fanfare
      if ((await free(d.A)) && (await free(d.B))) break;
      if (f < 0) { stuck = `no common box: A ${await key(d.A) || '-'} | B ${await key(d.B) || '-'}`; break; }
      await d.step(30);
      const k = await key(d.A);
      if (k === '' || k !== (await key(d.B))) continue;
      at.push(`${await pairOf(d.A)},${await pairOf(d.B)}`);
      const [me, other] = boxes % 2 === 0 ? [d.A, d.B] : [d.B, d.A];
      await me.keys(KEY.A); await d.step(4); await me.keys(0); await d.step(45);
      await other.keys(KEY.A); await d.step(4); await other.keys(0);
      boxes++;
      const gone = await d.until(async () => (await key(d.A)) !== k && (await key(d.B)) !== k, { max: 240 });
      if (gone < 0) { stuck = `box ${boxes}: ${k}; A ${await key(d.A) || '-'} | B ${await key(d.B) || '-'}`; break; }
    }
    await d.step(120); // the flags travel
    const lv = [await level(d.A), await level(d.B)];
    t.check('one Pokémon gained a level, the other did not', lv[0] === 51 && lv[1] === 50, `A ${lv[0]}, B ${lv[1]}`);
    t.check('after the battle each box is both players\': neither game stays at a box the other has passed', boxes >= 2 && !stuck,
      `${boxes} boxes pressed by both${stuck ? `; stuck: ${stuck}` : ''}; pair state/together at each box, A,B: ${at.join(' ')}`);
    const [fa, fb] = [await free(d.A), await free(d.B)], st = [await varGet(d.A, S.var), await varGet(d.B, S.var)];
    const story = [await shared(d.A), await shared(d.B)];
    t.check('both scripts ended and both games hold the same story flags and vars', fa && fb && st[0] !== 0 && st[0] === st[1] && story[0] === story[1],
      `free A ${fa} B ${fb}; scene var A ${st[0]} B ${st[1]}; shared story ${story[0] === story[1] ? 'equal' : `A ${story[0]} | B ${story[1]}`}`);
  } finally { await d.close(); }
}
