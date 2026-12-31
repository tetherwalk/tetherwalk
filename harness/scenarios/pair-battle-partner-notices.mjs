// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-partner-notices: two things a partner does that the other screen does not say. After a faint the partner
// chooses a replacement while this game only shows "Link standby..."; in a wild battle the partner can choose Run, which
// ends the battle for both. Each is told in a notice.
// Invented memory setup: each player's Pokémon (givePokemon) and B's battler left at 1 HP, burnt, so it faints on the turn.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, BM } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { ACTION_CURSOR, CB2_PARTY_MENU, GROWL, TACKLE, strong, both, tap, waitTurn, startBattle, chooseMove } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, RUN_AT } from './wild-pair-battle.mjs';
import { msgRe } from '../lib/msg.mjs';

export const title = 'a pair battle says when the partner is choosing after a faint, and when they chose to run';
export const unlocked = true;

const { TREECKO, GROVYLE, MUDKIP, MARSHTOMP } = SPECIES;
const CHOOSING = msgRe('note.partner_choosing'), RAN = msgRe('note.partner_ran');

async function team(d) {
  const moves = [[GROWL, 40], [TACKLE, 35]];
  const mon = (species, slot) => strong(species, moves, { slot, count: 2 });
  await givePokemon(d.A, mon(TREECKO, 0)); await givePokemon(d.A, mon(GROVYLE, 1));
  await givePokemon(d.B, mon(MUDKIP, 0)); await givePokemon(d.B, mon(MARSHTOMP, 1));
}

export default async function (t, states) {
  if (PLACE.pairWhy || PLACE.poolWhy) { t.note(`not on this game yet: ${PLACE.pairWhy ?? PLACE.poolWhy}`); return; }
  let d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    await team(d);
    await startBattle(d);
    const bm = A.gBattleMons + 2 * BM.bytes;
    await d.A.w16(bm + BM.hp, 1);
    await d.A.w32(bm + 0x4C, 8); // burnt: faints at the end of the turn
    await chooseMove(d, d.A, 0, 0);
    await chooseMove(d, d.B, 2, 0);
    const open = await d.until(async () => (await d.B.r32(A.gMain + 4)) === CB2_PARTY_MENU, { max: 3600 });
    await d.step(300);
    const told = d.A.hasLog(CHOOSING), other = d.B.hasLog(CHOOSING);
    t.check('the partner chooses after a faint: A is told, B is not', open && told && !other,
      `B's party screen ${open}; told A ${told}, B ${other}`);
  } finally { await d.close(); }

  d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const moves = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(d.A, strong(TREECKO, moves, { slot: 0, count: 2 })); await givePokemon(d.A, strong(GROVYLE, moves, { slot: 1, count: 2 }));
    await givePokemon(d.B, strong(MUDKIP, moves));
    await startBattle(d);
    const bm = A.gBattleMons + 2 * BM.bytes;
    await d.B.w16(bm + BM.hp, 1); await d.A.w16(bm + BM.hp, 1);
    await d.A.w32(bm + 0x4C, 8); // burnt: B's only Pokemon faints at the end of the turn
    await chooseMove(d, d.A, 0, 0);
    await chooseMove(d, d.B, 2, 0);
    const down = msgRe('note.all_down');
    const at = await d.until(() => d.B.hasLog(down), { max: 3600 });
    await d.step(600);
    const n = d.B.logs.filter((l) => down.test(l)).length;
    t.check("B's team is all down: B is told once that A fights on, A is not", at >= 0 && n === 1 && !d.A.hasLog(down) && !d.A.hasLog(CHOOSING),
      `told B ${n} times, A ${d.A.hasLog(down)}; "choosing" in A ${d.A.hasLog(CHOOSING)}`);
  } finally { await d.close(); }

  d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await bothToRoute101(d);
    await team(d);
    await encounter(d, d.A);
    await waitTurn(d);
    await d.step(120);
    await d.A.w8(ACTION_CURSOR, RUN_AT);
    await tap(d, d.A, KEY.A, 60);
    await d.step(120);
    const told = d.B.hasLog(RAN), other = d.A.hasLog(RAN);
    t.check('A chooses Run while B still has its menu: B is told, A is not', told && !other, `told B ${told}, A ${other}`);
    await both(d, KEY.A, 30);
  } finally { await d.close(); }
}
