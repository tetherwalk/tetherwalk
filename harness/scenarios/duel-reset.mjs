// SPDX-License-Identifier: GPL-3.0-or-later

// duel-reset: a player resets in the middle of a duel between the two players and picks CONTINUE. Its game keeps the party, the
// money and the champion flag of its save (nothing copied before the duel is written into it); the partner's duel ends and its
// party is the one it had before it; both walk and a second duel runs to its end. Invented memory setup: as duel-permadeath.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { flag, givePokemon, inOverworld, pos, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { PLACE, sym } from '../lib/addr.mjs';
import { champions, duelRuns, snap, onlyFirst, STRONG, WEAK, FLAG_SYS_GAME_CLEAR } from './final-duel-link-battle.mjs';
import { synced, lua, tap, saveFromMenu } from './joint-save.mjs';
import { step, UI } from './pair-trade.mjs';
import { continueGame } from './reset-without-saving.mjs';

export const title = 'a reset in the middle of a duel: the loaded game keeps its save, the partner\'s duel ends, another duel runs';
export const unlocked = true;

// Tap through the "back to the last joint save" message and CONTINUE, when the game asks for it
export async function goBack(d, e) {
  const asked = await d.until(async () => (await lua(e, 'coop.client.must_reload')) === 'true', { max: 1200 });
  if (asked < 0) return false;
  for (let i = 0; i < 30 && (await inOverworld(e)); i++) {
    if ((await step(e))?.ui === UI.SAY) await tap(d, e, KEY.A);
    await d.step(20);
  }
  return (await continueGame(d, e)) >= 0;
}

// the party's own slots (the empty ones may hold leftovers)
const own = (s) => s.party.slice(0, s.n * MON.bytes * 2);

export const walks = async (d, e) => {
  const from = await pos(e);
  for (const dir of ['LEFT', 'RIGHT', 'DOWN', 'UP']) {
    let to = await d.walk(e, dir, 1);
    for (let i = 0; i < 30 && !to; i++) { await d.step(10); to = await pos(e); } // a step into a door: the save block moves
    if (!to) return false;
    if (to.map !== from.map || to.x !== from.x || to.y !== from.y) return true;
  }
  return false;
};

export default async function (t, states) {
  if (!PLACE.duel) { t.note('not on this game yet: no duel place'); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    const { A, B } = d;
    await champions(d);
    await givePokemon(A, { ...STRONG, species: PLACE.duel.strongB, slot: 0 });
    await givePokemon(B, { ...STRONG, species: PLACE.duel.weakA, slot: 0 });
    await onlyFirst(A); await onlyFirst(B);
    await d.until(() => synced(d), { max: 600 });
    await d.step(300);
    const money = (e) => lua(e, 'coop.client.save:money()').then(Number);
    const hp = (e) => e.r16(PLAYER_PARTY + MON.hp);
    const saved = await saveFromMenu(d, B);
    const hp0 = await hp(B), m0 = await money(B);
    t.check('joint save before the duel', saved.frames >= 0 && hp0 > 50, `${saved.frames} frames; HP ${hp0}, money ${m0}`);
    await d.step(120);
    await B.w16(PLAYER_PARTY + MON.hp, 50); // what the duel copies as "before" is not what the save holds
    const beforeA = await snap(A);

    const ask = async () => { await A.lua('coop.client:duel_allow(1) return "ok"'); return B.lua('return tostring(coop.duel(1))'); };
    const r = await ask();
    const turn = sym('HandleTurnActionSelectionState'), main = sym('gBattleMainFunc');
    const at = await d.until(async () => !(await inOverworld(A)) && ((await A.r32(main)) & ~1) === turn, { max: 9000 });
    await d.step(60);
    t.check('both in the duel, at the first turn', r === 'true' && at >= 0 && !(await inOverworld(B)), `asked ${r}; ${at} frames`);

    await B.reset();
    const on = await continueGame(d, B);
    await d.step(600);
    t.check('B resets and picks CONTINUE: in the world, no duel left', on >= 0 && (await lua(B, 'coop.client.pair.state')) === 'nil',
      `${on} frames; B ${await lua(B, 'coop.client.pair.state')}`);
    t.check('B has the party of its save, not the one copied before the duel', (await hp(B)) === hp0, `HP ${await hp(B)} (saved ${hp0}, 50 when the duel began)`);
    t.check('and its save\'s money and champion flag', (await money(B)) === m0 && (await flag(B, FLAG_SYS_GAME_CLEAR)) === 1,
      `money ${await money(B)} (saved ${m0}), flag ${await flag(B, FLAG_SYS_GAME_CLEAR)}`);
    // the pair's rule for a reset without saving: the partner goes back to the last joint save too
    const went = await goBack(d, A);
    const aState = await lua(A, 'coop.client.pair.state');
    t.check('A\'s duel ends and A is back on the joint save', went && (await inOverworld(A)) && aState === 'nil', `went back ${went}; A ${aState}`);
    const afterA = await snap(A);
    t.check('A has the party of the joint save', afterA.n === beforeA.n && own(afterA) === own(beforeA), `${beforeA.n} -> ${afterA.n}`);
    for (let i = 0; i < 12; i++) { await A.press(KEY.B, 4, 4); await d.step(30); } // FireRed: the recap after CONTINUE
    await d.until(() => synced(d), { max: 1800 });
    t.check('A walks', await walks(d, A), JSON.stringify(await pos(A)));
    t.check('B walks', await walks(d, B), JSON.stringify(await pos(B)));

    await d.step(300);
    const before = { A: await snap(A), B: await snap(B) };
    const again = await ask();
    t.check('a second duel can be asked for', again === 'true', `${again}; A lock ${await lua(A, 'coop.client.pair:busy()')}`);
    // same Pokémon on both sides: the winner is the game's choice; only that it starts, is fought and ends is looked at
    const left = await d.until(async () => !(await inOverworld(A)) && !(await inOverworld(B)), { max: 900 });
    t.check('both games enter the second duel', left >= 0, `${left} frames`);
    let back = false;
    for (let i = 0; i < 1500 && !back; i++) {
      back = (await inOverworld(A)) && (await inOverworld(B));
      for (const e of [A, B]) await e.keys((await inOverworld(e)) ? 0 : KEY.A);
      await d.step(4);
      await A.keys(0); await B.keys(0);
      await d.step(14);
    }
    await d.step(300);
    t.check('the second duel ends and both are back', back && (await lua(A, 'coop.client.pair.state')) === 'nil' && (await lua(B, 'coop.client.pair.state')) === 'nil',
      `back ${back}; ${await d.diag()}`);
  } finally { await d.close(); }
}
