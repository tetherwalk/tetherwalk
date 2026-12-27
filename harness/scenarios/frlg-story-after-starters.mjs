// SPDX-License-Identifier: GPL-3.0-or-later

// frlg-story-after-starters: FireRed's story after the starters, up to Oak's parcel. (1) The first rival battle: after both
// picked, each walks to the lab's exit row and the rival stops them; each game plays its own original battle (no pair: the rival
// is not in the pair table), against the starter that counters that player's own, and both get control
// back with the rival beaten (FLAG_BEAT_RIVAL_IN_OAKS_LAB, the lab's var 4 in both). FireRed's first rival battle may be lost.
// (2) Oak's parcel: both enter Viridian City's Poke Mart, the clerk's scene (a shared story scene) gives the parcel in both games
// and moves the lab's var to 5. (3) The parcel delivered: both in the lab, A talks to Oak: the Pokedex scene runs and both get
// control back with the Pokedex (FLAG_SYS_POKEDEX_GET).
// Pass = both get control back within a bound, both get their outcome, no endless wait, flags equal.
// Invented memory setup (it does not exist in the game): (1) as frlg-starters-pick (the lab's var 1, Oak shown, both warped to the lab's door);
// (2) the lab's var 4 and the rival beaten, both warped from Pallet's house door to the Mart's door; (3) the lab's var 5 and the
// Mart's var 1 (what the parcel scene leaves; the parcel itself is not needed by Oak's script), warped to the lab's door.
// Only on a game with PLACE.lab (FireRed).
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, pos, posStr, inOverworld, warpVia, flag, setFlag, setVar, varGet, partyMon, PLAYER_PARTY } from '../lib/game.mjs';
import { PLACE, sym, K, REC } from '../lib/addr.mjs';
import { LAB, atTheLab, both, toBall, finishPicks, free, clearFlag, yesno, stepTo, st, route, awaitConfirm, isThird, hostGives, openBall } from './frlg-starters-pick.mjs';

export const title = 'FireRed: the first rival battle in both games, Oak\'s parcel from the Mart, the parcel delivered and the Pokedex';

const PARCEL = PLACE.parcel;
const BOUND = 12000; // frames a scene or a battle may take before the wait counts as endless: 200 s (the first battle has Oak's
// lessons between the turns, and both sides lower stats with Growl, Tail Whip)
const ENEMY = sym('gEnemyParty');
const SUB_ORDER = ['GAEM', 'GAME', 'GEAM', 'GEMA', 'GMAE', 'GMEA', 'AGEM', 'AGME', 'AEGM', 'AEMG', 'AMGE', 'AMEG',
  'EGAM', 'EGMA', 'EAGM', 'EAMG', 'EMGA', 'EMAG', 'MGAE', 'MGEA', 'MAGE', 'MAEG', 'MEGA', 'MEAG'];
export async function enemySpecies(e) {
  if (K.MON_PLAIN) return (await partyMon(e, 0, ENEMY)).species; // CFRU keeps the substructures in the clear
  const b = await e.rr(ENEMY, 100);
  const pid = b.readUInt32LE(0), ot = b.readUInt32LE(4);
  if (!pid && !ot) return 0;
  const g = SUB_ORDER[pid % 24].indexOf('G') * 12;
  return (b.readUInt32LE(32 + g) ^ pid ^ ot) & 0xffff;
}
const lua = (e, x) => e.lua(`return tostring(${x})`);
const labVar = (e) => varGet(e, LAB.scene);

// Plays both games with A (B on a yes/no) until done(e) holds in both and both are free. Returns the frames used or -1 past
// BOUND; `seen(e, k)` runs every press (what a battle shows)
// rr41: each player also holds the partner's starter, and Radical Red's rival can faint the lead; the battle's party
// menu then opens with the cursor on the fainted Pokemon, where A shows a message that A does not close (see the phase notes).
// On that menu the scenario first moves the cursor (gPartyMenu.slotId, pret's +9) RIGHT to the second slot (one DOWN went to
// CANCEL), then A sends it out
async function sendOutKey(e) {
  if (REC.id !== 'rr41' || (await e.r32(A.gMain + 4)) !== PARTY_MENU) return KEY.A;
  const slot = await e.r8(PARTY_CURSOR);
  return slot < 6 && (await e.r16(PLAYER_PARTY + slot * 100 + 86)) === 0 ? KEY.RIGHT : KEY.A;
}
export async function playBoth(d, done, seen = null, bound = BOUND) {
  for (let used = 0; used < bound; used += 18) {
    const ok = [];
    for (const e of [d.A, d.B]) ok.push((await free(e)) && (await done(e)));
    if (ok[0] && ok[1]) return used;
    const keys = [];
    for (const [k, e] of [d.A, d.B].entries()) {
      if (seen) await seen(e, k);
      keys.push(ok[k] ? 0 : (await yesno(e)) ? KEY.B : await sendOutKey(e));
    }
    await d.A.keys(keys[0]); await d.B.keys(keys[1]); await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}
const storyLogs = (e, from) => e.logs.slice(from).filter((l) => !/^@@/.test(l)).slice(-10).join(' | ');
const BATTLE_MAIN = sym('BattleMainCB2') | 1;
const PARTY_MENU = sym('CB2_UpdatePartyMenu') | 1, PARTY_CURSOR = sym('gPartyMenu') + 9;
async function flagsLine(e, ids, vars) {
  const f = [];
  for (const id of ids) f.push(await flag(e, id));
  const v = [];
  for (const x of vars) v.push(await varGet(e, x));
  return `flags ${f.join('')} vars ${v.join(',')}`;
}

export default async function (t, states) {
  if (!LAB) { t.note('not on this game: no PLACE.lab'); return; }

  // ---- (1) the first rival battle
  t.note('invented setup (1): as frlg-starters-pick; A takes Bulbasaur and B Charmander at once, then both walk to the lab\'s exit row');
  let d = await atTheLab(t, states);
  try {
    // the host picks first (Bulbasaur), the guest waits and then takes Charmander; the rival takes the third ball (Squirtle) in both
    const third = process.env.COOP_FRLG_STARTERS_PICK_RULE ? process.env.COOP_FRLG_STARTERS_PICK_RULE === 'third' : await isThird(d.A);
    if (third) {
      await toBall(d, d.A, 0); await toBall(d, d.B, 2, 'above');
      await openBall(d, d.A, 0);
      await d.A.press(KEY.A, 4, 10); await d.step(60);
      await hostGives(d);
      await openBall(d, d.B, 2);
      await d.B.press(KEY.A, 4, 10);
    } else {
      await toBall(d, d.A, 0); await toBall(d, d.B, 2);
      await both(d, KEY.A, 4);
      await awaitConfirm(d, [[d.A, 0], [d.B, 2]]);
      await d.step(30);
      await both(d, KEY.A, 40);
    }
    const picked = await finishPicks(d);
    t.check('(1) both picked (Bulbasaur, Charmander) and are free', picked >= 0, `${picked} frames`);
    // A later rival battle (Cerulean City, 4 Pokemon, pair table kind 5) is not split on FireRed: no small rival picture exists
    // there, and a split would show the same rival twice with the same portrait; the rival fights alone with the full party
    const split = await d.A.lua('local K = require("data.symbols").const; local r = require("lib.pair").decide({ a = 332, b = 0, flags = K.BT_TRAINER, mode = K.TB_SINGLE_NO_INTRO_TEXT }, function() return false end); return tostring(r and r.lone) .. " " .. tostring(r and r.split) .. " " .. tostring(next(require("data.sprites").small_rival_pic))');
    t.check('(1) a later rival battle (Cerulean) is not split on FireRed: the rival alone with the full party (no small rival picture)',
      split === 'true false nil' || (REC.id === 'rr41' && /^true (false|nil) /.test(split)), split); // rr41: the art is not approved, so no sprite table of its own
    const from = [d.A.logs.length, d.B.logs.length];
    await stepTo(d.A, LAB.rival[0], LAB.rival[1] - 1);
    await stepTo(d.B, LAB.rival[0] + 1, LAB.rival[1] - 1);
    await d.A.keys(KEY.DOWN); await d.B.keys(KEY.DOWN); await d.step(20); await d.A.keys(0); await d.B.keys(0);
    const rival = [0, 0];
    const used = await playBoth(d, async (e) => (await labVar(e)) === LAB.beaten && (await flag(e, LAB.beatenFlag)) === 1,
      async (e, k) => { if ((await e.r32(A.gMain + 4)) === BATTLE_MAIN) rival[k] = await enemySpecies(e); });
    t.check('(1) the rival stops both at the exit row; each plays its own battle and both get control back with the rival beaten (var 4)',
      used >= 0, `${used} frames; A ${posStr(await pos(d.A))} var ${await labVar(d.A)}; B ${posStr(await pos(d.B))} var ${await labVar(d.B)}; ` +
      `A ${await st(d.A)} ${storyLogs(d.A, from[0])}; B ${await st(d.B)} ${storyLogs(d.B, from[1])}${used >= 0 ? '' : '; ' + await d.diag()}`);
    // the rival taking ball t leads with LAB.counter[(t + 1) % 3] (FireRed: the ball's own species; Radical Red: the Kanto species its script
    // picks for that line); A took ball 0 and B ball 2, so the third ball is 1
    const thirdLead = LAB.counter[2];
    if (third || LAB.regionVar) {
      const offered = [];
      for (const e of [d.A, d.B]) offered.push(LAB.regionVar ? await e.r16(PLACE.extVars + (LAB.regionVar - 0x5000) * 2) : 0); // CFRU: vars 0x5000.. are an EWRAM array of their own
      const lead = [(await partyMon(d.A, 0)).species, (await partyMon(d.B, 0)).species];
      t.note(`shared starter: starter region var A ${offered[0]}, B ${offered[1]}; picks A ${lead[0]}, B ${lead[1]}; rival leads A ${rival[0]}, B ${rival[1]}`);
      t.check('(1) both games offer the same three starters (same starter region) and each player holds a different one of them',
        offered[0] === offered[1] && lead[0] === LAB.species[0] && lead[1] === LAB.species[2] && lead[0] !== lead[1], `region A ${offered[0]}, B ${offered[1]}; picks A ${lead[0]}, B ${lead[1]}`);
      t.check('(1) both rivals take the same remaining third starter (' + LAB.names[1] + ' line: species ' + thirdLead + ')',
        rival[0] === thirdLead && rival[1] === thirdLead, `rival A ${rival[0]}, B ${rival[1]}`);
    }
    if (!(third || LAB.regionVar)) t.check('(1) the rival\'s lead follows the rule: the counter of each player\'s own starter (A Bulbasaur: Charmander; B Charmander: Squirtle)',
      rival[0] === LAB.counter[0] && rival[1] === LAB.counter[2], `rival A ${rival[0]}, B ${rival[1]}`);
    await d.step(120);
    const ids = [0x28, 0x29, 0x2A, 0x2B, LAB.rivalGone, LAB.beatenFlag], vars = [LAB.scene];
    const fa = await flagsLine(d.A, ids, vars), fb = await flagsLine(d.B, ids, vars);
    t.check('(1) flags and the lab\'s var equal in both games after the battle', fa === fb, `A ${fa}; B ${fb}`);
    if (third) {
      // (4) the later rival scripts (Route 22's early battle among them) read the same line: the minimal guard of the shared starter (the Route 22
      // trigger itself was not driven): all 30 compares still rewritten after the battle and the line equal in both games
      const pa = await lua(d.A, 'coop.client.rival:patched()'), pb = await lua(d.B, 'coop.client.rival:patched()');
      const ra = await varGet(d.A, K.VAR_COOP_RIVAL - 0x4000), rb = await varGet(d.B, K.VAR_COOP_RIVAL - 0x4000);
      t.check('(4) after the first battle the rival\'s 30 compares stay rewritten and VAR_COOP_RIVAL is equal in both games (Route 22 reads the same line)',
        pa === "30" && pb === "30" && ra === 3 && rb === 3, `patched A ${pa}, B ${pb}; line A ${ra}, B ${rb}`);
    }
  } finally { await d.close(); }

  // ---- (2) Oak's parcel at Viridian City's Mart
  t.note('invented setup (2): both new games with the lab\'s var 4 and the rival beaten, warped to the Mart\'s door');
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) { await setVar(e, LAB.scene, LAB.beaten); await setFlag(e, LAB.beatenFlag); }
    const from = [d.A.logs.length, d.B.logs.length];
    await warpVia(d.B, PARCEL.group, PARCEL.map, PARCEL.entry[0], PARCEL.entry[1], { adv: (n) => d.step(n) });
    await warpVia(d.A, PARCEL.group, PARCEL.map, PARCEL.entry[0], PARCEL.entry[1], { adv: (n) => d.step(n) });
    const used = await playBoth(d, async (e) => (await varGet(e, PARCEL.var)) === 1 && (await labVar(e)) === PARCEL.labValue);
    const items = [await lua(d.A, `coop.client.save:item_count(${PARCEL.item})`), await lua(d.B, `coop.client.save:item_count(${PARCEL.item})`)];
    t.check('(2) the clerk\'s parcel scene runs in both games; both get control back with the parcel and the lab\'s var 5',
      used >= 0 && items[0] === '1' && items[1] === '1',
      `${used} frames; parcels A ${items[0]}, B ${items[1]}; A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; ` +
      `A ${await st(d.A)} ${storyLogs(d.A, from[0])}; B ${await st(d.B)} ${storyLogs(d.B, from[1])}`);
    await d.step(120);
    const fa = await flagsLine(d.A, [LAB.beatenFlag], [LAB.scene, PARCEL.var]), fb = await flagsLine(d.B, [LAB.beatenFlag], [LAB.scene, PARCEL.var]);
    t.check('(2) flags and vars equal in both games', fa === fb, `A ${fa}; B ${fb}`);
  } finally { await d.close(); }

  // ---- (3) the parcel delivered: Oak's Pokedex scene
  t.note('invented setup (3): the lab\'s var 5, the Mart\'s var 1, Oak shown, the rival beaten; both warped to the lab\'s door; A talks to Oak');
  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    for (const e of [d.A, d.B]) {
      await setVar(e, LAB.scene, PARCEL.labValue); await setVar(e, PARCEL.var, 1);
      await setFlag(e, LAB.beatenFlag); await clearFlag(e, LAB.oak); await setFlag(e, LAB.rivalGone); // the rival left the lab
    }
    await warpVia(d.B, LAB.group, LAB.map, LAB.entry[0], LAB.entry[1], { adv: (n) => d.step(n) });
    await warpVia(d.A, LAB.group, LAB.map, LAB.entry[0], LAB.entry[1], { adv: (n) => d.step(n) });
    await stepTo(d.B, 7, 5);
    const p = await stepTo(d.A, 6, 4);
    await d.A.press(KEY.UP, 2, 10);
    const from = [d.A.logs.length, d.B.logs.length];
    await d.A.press(KEY.A, 4, 4);
    const used = await playBoth(d, async (e) => (await flag(e, LAB.dexFlag)) === 1);
    t.check('(3) A gives Oak the parcel: the Pokedex scene runs; both get control back with the Pokedex', used >= 0,
      `${used} frames; A from ${posStr(p)} now ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}; dex A ${await flag(d.A, LAB.dexFlag)}, B ${await flag(d.B, LAB.dexFlag)}; ` +
      `A ${await st(d.A)} ${storyLogs(d.A, from[0])}; B ${await st(d.B)} ${storyLogs(d.B, from[1])}`);
    await d.step(120);
    const fa = await flagsLine(d.A, [LAB.dexFlag, LAB.rivalGone], [LAB.scene]), fb = await flagsLine(d.B, [LAB.dexFlag, LAB.rivalGone], [LAB.scene]);
    t.check('(3) flags and the lab\'s var equal in both games', fa === fb, `A ${fa}; B ${fb}`);
  } finally { await d.close(); }
}
