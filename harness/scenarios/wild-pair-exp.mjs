// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-exp: experience (setting `exp`) and each player's target. A carries two Pokémon and B one. Turn 1: A
// switches the first for the second (the switch trick) and B attacks the wild Pokémon the game does NOT offer (chooses the target).
// Turn 2: A attacks the wild Pokémon the game does not offer, which has 1 HP, and knocks it out. This shows that each one chooses
// whom to attack (only the chosen one goes down) and how that wild Pokémon's experience is split among the three participants:
// (1) "original": as in Emerald, equally among the living participants (also the one that switched out).
// (2) "half": half for each player and then among their participants: each of A's gets half of what B's gets.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), WILD_HP for the wild Pokémon
// (1 for the one A knocks out), and the wild Pokémon with only Growl. Single sections: COOP_P21=1,2
// The wild Pokémon also get defense 40: with their own (5-7) a critical hit from B's first Tackle (1300-1850) takes a 999 HP one
// to 0 and A has only one target left.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, givePokemon, benchOptions } from '../lib/game.mjs';
import { waitTurn, tap, pairState, strong, chooseMove, chooseSwitch, enemyMoves, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, runBy, last, RAN } from './wild-pair-battle.mjs';
import { setHp, hp, menuOf } from './wild-pair-catch-one-rule.mjs';
import { sym, fn, SPECIES, K, REC, PLACE } from '../lib/addr.mjs';

// pret's gCritMultiplier, for the check details only; 1.9.2 has none (null there)
const CRIT = (() => { try { return sym('gCritMultiplier'); } catch { return null; } })();

export const title = 'each player chooses which wild Pokémon to attack; experience "original" (switch trick) and "half for each player"';
export const unlocked = true;

// the three participants: A's first (switched out) and second, B's one. A place may name others (PLACE.expTrio): the checks
// need the three to get the same per-Pokémon factors, and expansion's B_UNEVOLVED_EXP_MULTIPLIER gives x1.2 to one past its
// evolution level, so on an image with empty species rows the three must all be valid evolvers
const TRIO = PLACE.expTrio ?? { ids: [SPECIES.TREECKO, SPECIES.TORCHIC, SPECIES.MUDKIP], names: ['Treecko', 'Torchic', 'Mudkip'] };
const [TREECKO, TORCHIC, MUDKIP] = TRIO.ids, [N1, N2, N3] = TRIO.names;
const WILD_HP = 999; // CFRU's critical hit (x10 here) with its own damage formula can take 999 to 0 (a flake: the dead foe left the target menu with one choice)
const CURSOR = sym('gMultiUsePlayerCursor'); // gMultiUsePlayerCursor (pret, bench only): the target under the cursor
// gBattlerControllerFuncs and HandleInputChooseMove (pret, bench only): after FIGHT, the move menu arrives when the
// battle (over the cable) sends the order; an A pressed earlier is lost
const FUNCS = sym('gBattlerControllerFuncs'), CHOOSE_MOVE = fn('HandleInputChooseMove');
// FIGHT with the move in slot `slot` and, in the target choice, the opponent the game does not offer (or `target`)
export async function chooseMoveAt(d, e, b, slot, target) {
  const c = await e.r8(ACTION_CURSOR + b);
  if (c & 1) await tap(d, e, KEY.LEFT);
  if (c & 2) await tap(d, e, KEY.UP);
  await tap(d, e, KEY.A, 40);
  await d.until(async () => (await e.r32(FUNCS + b * 4)) >>> 0 === CHOOSE_MOVE, { max: 600 });
  const m = await e.r8(MOVE_CURSOR + b);
  if ((m & 1) !== (slot & 1)) await tap(d, e, slot & 1 ? KEY.RIGHT : KEY.LEFT);
  if ((m & 2) !== (slot & 2)) await tap(d, e, slot & 2 ? KEY.DOWN : KEY.UP);
  // A can be lost (the move menu still takes the next keys): press it until the controller has left the move menu
  for (let i = 0; i < 6; i++) {
    await tap(d, e, KEY.A, 40);
    await d.step(20);
    if (((await e.r32(FUNCS + b * 4)) >>> 0) !== CHOOSE_MOVE) break;
  }
  await d.step(40); // the target menu arrives over the cable after the move: a RIGHT pressed earlier is lost (a flake under load)
  const first = await e.r8(CURSOR);
  const want = target ?? (first ^ 2);
  for (let i = 0; i < 8 && (await e.r8(CURSOR)) !== want; i++) await tap(d, e, want === 1 ? KEY.RIGHT : KEY.LEFT, 30); // battler 1 stands on the right, 3 on the left
  const chosen = await e.r8(CURSOR);
  await tap(d, e, KEY.A, 40);
  return { first, chosen };
}
const menuB = (d) => menuOf(d.B, 2);

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; } // the wild pair
  const want = (n) => !process.env.COOP_P21 || process.env.COOP_P21.split(',').includes(String(n));
  // the second move and the wild ones' only move must do nothing: Growl, or PLACE.harmlessMove where Growl hurts
  const HARMLESS = PLACE.harmlessMove ?? GROWL;
  const mv = [[TACKLE, 35], [HARMLESS, 40]];
  for (const [n, rule] of [[1, 'original'], [2, 'half']]) {
    if (!want(n)) continue;
    if (rule === 'half' && PLACE.halfWhy) { t.note(`(2) "half" not on this game yet: ${PLACE.halfWhy}`); continue; }
    const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
    try {
      await d.connect();
      await benchOptions(d); // the game's EXP and evolution options on where the bench save has them off
      // exp_pair pinned at the game's own split (100): the checks compare the participants' shares, and the default is 175
      await d.A.lua(rule === 'half' ? 'coop.client.pair.rules = { exp = "half", exp_pair = 100 }' : 'coop.client.pair.rules.exp_pair = 100');
      await givePokemon(d.A, strong(TREECKO, mv, { slot: 0, count: 2, ...PLACE.expMons }));
      await givePokemon(d.A, strong(TORCHIC, mv, { slot: 1, count: 2, ...PLACE.expMons }));
      await givePokemon(d.B, strong(MUDKIP, mv, { ...PLACE.expMons }));
      t.note(`invented setup: A with ${N1} and ${N2}, B with ${N3}, level ${PLACE.expMons?.level ?? 50} (Tackle and ${HARMLESS === GROWL ? 'Growl' : `move ${HARMLESS}`}); experience rule "${rule}"`);
      await bothToRoute101(d);
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      t.check(`(${n}) wild pair battle`, legs >= 0 && turn && (await pairState(d.B)) === 'battle', turn ? '' : await d.diag());
      await enemyMoves(d, HARMLESS);
      await setHp(d.A, 1, WILD_HP); await setHp(d.A, 3, WILD_HP);
      // Both wild Pokémon get defense 40 (a level 2-3 one has 5-7): B's Tackle then does about 120 (240 with a critical hit) and never
      // takes the 999 HP to 0
      for (const b of [1, 3]) await d.A.w16(A.gBattleMons + b * BM.bytes + BM.species + 0x04, 40); // the defense follows the species (a game with a different struct: +0x14)
      // 1.9.2 scales the experience by both levels (Gen 5: ((2L + 10) / (L + Lp + 10))^2.5, then +1): a level 2-3 wild Pokémon gives
      // a level 50 one 1 EXP, whatever the split (CFRU's getexp is the same: PLACE.scaledExp). There the wild pair is level 50 too (the yield's level, gBattleMons[].level)
      if (REC.engine === 'expansion' || PLACE.scaledExp) for (const b of [1, 3]) await d.A.w8(A.gBattleMons + b * BM.bytes + (K.BM_LEVEL ?? 0x2A), PLACE.expMons?.level ?? 50);
      // turn 1: A switches Treecko for Torchic; B uses Tackle on the wild Pokémon the game does not offer
      const sw = await chooseSwitch(d, d.A, 0, TORCHIC);
      await d.until(() => menuB(d), { max: 3 * 3600 });
      const tb = await chooseMoveAt(d, d.B, 2, 0);
      await waitTurn(d, { fresh: true, max: 3 * 3600 });
      const h1 = [await hp(d.A, 1), await hp(d.A, 3)], other = tb.chosen ^ 2;
      t.check(`(${n}) B chooses the target: offered ${tb.first}, chosen ${tb.chosen}; only the chosen one goes down`,
        sw.found && (tb.chosen === 1 || tb.chosen === 3) && tb.chosen !== tb.first
          && h1[tb.chosen === 1 ? 0 : 1] < WILD_HP && h1[other === 1 ? 0 : 1] === WILD_HP, `switch ${JSON.stringify(sw)}; HP ${h1}; damage ${(await d.A.r32(sym('gBattleMoveDamage'))) | 0}${CRIT ? `, critical x${await d.A.r8(CRIT)}` : ''}`);
      // turn 2: A (Torchic) uses Tackle on the wild Pokémon the game does not offer, which is left at 1 HP; B uses Growl
      await waitTurn(d, { max: 3 * 3600 });
      await enemyMoves(d, HARMLESS); // A's Torchic has just come in: its accuracy is back to 0
      const ta = await chooseMoveAt(d, d.A, 0, 0);
      await setHp(d.A, ta.chosen, 1); await setHp(d.A, ta.chosen ^ 2, WILD_HP);
      await d.until(() => menuB(d), { max: 3 * 3600 });
      await chooseMove(d, d.B, 2, 1);
      await waitTurn(d, { fresh: true, max: 3 * 3600 });
      const h2 = [await hp(d.A, 1), await hp(d.A, 3)];
      t.check(`(${n}) A chooses the target: offered ${ta.first}, chosen ${ta.chosen}; that one faints and the other does not`,
        (ta.chosen === 1 || ta.chosen === 3) && ta.chosen !== ta.first && h2[ta.chosen === 1 ? 0 : 1] === 0 && h2[ta.chosen === 1 ? 1 : 0] > 0,
        `HP ${h2}`);
      const rounds = await runBy(d, d.A, 0, 1);
      const r = [await last(d.A), await last(d.B)];
      const ex = [await last(d.A, 'exp[1]'), await last(d.A, 'exp[2]'), await last(d.B, 'exp[1]')].map(Number);
      const ok = rule === 'original'
        ? ex[0] > 0 && ex[0] === ex[1] && ex[1] === ex[2]
        : ex[0] > 0 && ex[0] === ex[1] && ex[2] > ex[0] && Math.abs(ex[2] - 2 * ex[0]) <= 2;
      t.check(rule === 'original'
        ? `(${n}) "original": the three participants (${N1}, which switched out, ${N2} and ${N3}) get the same`
        : `(${n}) "half": each of A's two gets half of what B's ${N3} gets`,
        rounds >= 0 && r[0] === RAN && r[1] === RAN && ok, `rounds ${rounds}; result A ${r[0]}, B ${r[1]}; experience ${N1} ${ex[0]}, ${N2} ${ex[1]}, ${N3} ${ex[2]}`);
    } finally { await d.close(); }
  }
}
