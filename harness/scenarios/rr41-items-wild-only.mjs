// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-items-wild-only: the rule "items in wild battles only" on Radical Red. CFRU's "items cannot be used" gate has no link mask for the
// items_mask literal to clear, so the stub's items_gate (a bl hook on that gate, patches/games/frlg.c) refuses the bag in a pair battle
// against trainers when the rule is on (RULE_WILD_ITEMS, bit 6 of the mailbox RULES byte). Two legs on the route pair of the "route102" state:
// the rule "wild_only" (B's BAG choice is refused: the bag never opens and the battle stays at the turn selection) and the default "yes"
// (the same choice opens B's bag, the control).
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-items-wild-only
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon } from '../lib/game.mjs';
import { sym, REC, PLACE, SPECIES, FAMILY_BASE } from '../lib/addr.mjs';

export const title = 'Radical Red, Emerald and FireRed: items in wild battles only (against trainers the bag is refused; the default rule opens it)';
export const unlocked = true;
export function skip() {
  if (!['rr41', 'bpee', 'bpre'].includes(FAMILY_BASE)) return `Radical Red 4.1 (COOP_BENCH_UNLOCK=rr41), Emerald or FireRed only; the active ROM is ${REC.id}`; // the originals run it too (the bag is refused the same way)
  return undefined;
}

const TURN_SELECT = sym('HandleTurnActionSelectionState'), MAIN_FUNC = sym('gBattleMainFunc');
const BAG_RUN = sym('CB2_BagMenuRun'), FADE_ACTIVE = sym('gPaletteFade+0x7');
const ACTION_CURSOR = sym('gActionSelectionCursor');
const pairState = (e) => e.lua('return tostring(coop.client.pair.state)');
const bagOpen = async (e) => ((await e.r32(A.gMain + 4)) & ~1) === BAG_RUN && !((await e.r8(FADE_ACTIVE)) & 0x80);
const tap = async (d, e, key, wait = 20) => { await e.keys(key); await d.step(4); await e.keys(0); await d.step(wait); };

export default async function (t, states) {
  for (const rule of ['wild_only', 'yes']) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await d.A.lua(`coop.client.pair.rules = { items = "${rule}" }`);
      const strong = { level: 50, exp: 117360, hp: 200, stat: 300, moves: [[57, 15]], ...PLACE.pair.strong };
      await givePokemon(d.A, { ...strong, species: SPECIES.TREECKO });
      await givePokemon(d.B, { ...strong, species: SPECIES.MUDKIP });
      for (const [dir, n] of PLACE.trainer.sight) await d.walk(d.A, dir, n);
      for (let i = 0; i < 60 && (await pairState(d.A)) !== 'battle'; i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
      const sel = await d.until(async () => ((await d.A.r32(MAIN_FUNC)) & ~1) === TURN_SELECT, { max: 3600 });
      await d.step(60);
      const rules = await d.A.lua('return tostring(coop.client.box:u8("RULES"))');
      t.check(`(${rule}) both in the pair battle at the first turn selection`, sel >= 0 && (await pairState(d.B)) === 'battle', `RULES ${rules}`);
      // B: wait for its menu, put the cursor on BAG (right) and choose it
      const menu = await d.until(async () => ((await d.B.r32(sym('gBattlerControllerFuncs') + 8)) & ~1) === sym('HandleInputChooseAction#1'), { max: 3600 });
      if ((await d.B.r8(ACTION_CURSOR + 2)) !== 1) await tap(d, d.B, KEY.RIGHT);
      await tap(d, d.B, KEY.A, 30);
      let opened = -1;
      for (let i = 0; i < 900 && opened < 0; i += 30) { await d.step(30); if (await bagOpen(d.B)) opened = i; }
      const note = `B menu ${menu}; bag opened at frame ${opened}; RULES ${rules}`;
      if (rule === 'wild_only') t.check('(wild_only) B\'s BAG choice against trainers is refused: the bag never opens within 900 frames', opened < 0 && (Number(rules) & 64) === 64, note);
      else t.check('(yes) the default rule: the same choice opens B\'s bag', opened >= 0 && (Number(rules) & 64) === 0, note);
    } finally { await d.close(); }
  }
}
