// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { inOverworld, givePokemon } from '../lib/game.mjs';
import { K, PLACE, SPECIES, sym } from '../lib/addr.mjs';
import { strong, startBattle, enemyMoves, waitTurn, chooseMove, actionMenu, tap, fightToEnd, last, party, both, pairState, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'a Mega Evolution in a pair battle on a CFRU hack leaves the battle scripts stack whole; both back in the overworld';
export const unlocked = true;
export function skip() {
  if (!PLACE.mega) return 'needs a game whose battle engine has Mega Evolution (PLACE.mega: CFRU hacks)';
  return undefined;
}

const CTRL_FUNCS = sym('gBattlerControllerFuncs'), CHOOSE_MOVE = sym('HandleInputChooseMove'), RESOURCES = sym('gBattleResources'), BUFFER_A = sym('gBattleBufferA');
const { MUDKIP } = SPECIES;
// gBattleResources->battleScriptsStack (pret's layout, CFRU's base): 8 pointers, then the size byte
const stackSize = async (e) => { const r = await e.r32(RESOURCES); if (!r) return -1; const s = await e.r32(r + 8); return s ? e.r8(s + 0x20) : -1; };
const fixed = (e) => e.lua('local p = coop.client.pair; return tostring(p and p.stack_fixed or 0)');

// FIGHT, then START in the move menu (CFRU's Mega trigger), then the move of slot `slot`. Returns null when the move menu does not
// open, else whether the game offered the Mega Evolution there: canMegaEvolve in the move request, read on the player's own screen
export async function chooseMega(d, e, b, slot) {
  await d.until(() => actionMenu(e, b), { max: 3600 });
  const c = await e.r8(ACTION_CURSOR + b);
  if (c & 1) await tap(d, e, KEY.LEFT);
  if (c & 2) await tap(d, e, KEY.UP);
  await tap(d, e, KEY.A, 40);
  const open = await d.until(async () => ((await e.r32(CTRL_FUNCS + 4 * b)) & ~1) === CHOOSE_MOVE, { max: 600 });
  await d.step(30);
  const offered = K.CFRU_CMS_MEGA === undefined || (await e.r8(BUFFER_A + b * 0x200 + K.CFRU_CMS_MEGA)) !== 0;
  await tap(d, e, KEY.START, 40);
  const m = await e.r8(MOVE_CURSOR + b);
  if ((m & 1) !== (slot & 1)) await tap(d, e, slot & 1 ? KEY.RIGHT : KEY.LEFT);
  if ((m & 2) !== (slot & 2)) await tap(d, e, slot & 2 ? KEY.DOWN : KEY.UP);
  await tap(d, e, KEY.A, 40);
  await tap(d, e, KEY.A, 40);
  return open >= 0 ? offered : null;
}

export default async function (t, states) {
  const M = PLACE.mega;
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]]; // Tackle in slot 1: fightToEnd's move cursor
    await givePokemon(d.A, strong(M.species, mv, { item: M.item }));
    await givePokemon(d.B, strong(MUDKIP, mv));
    t.note(`invented setup: A with a level 50 ${M.names} (Growl, Tackle), B with a level 50 Mudkip; the opponents only with Growl`);
    const ok = await startBattle(d);
    await enemyMoves(d, GROWL);
    const f0 = await both(d);
    t.check('(1) in the battle: A\'s lead on the left and B\'s Mudkip on the right, in both', ok && f0[0] === `0:${M.species} 3:${MUDKIP}` && f0[1] === f0[0], `A ${f0[0]}, B ${f0[1]}`);
    const menu = await chooseMega(d, d.A, 0, 1);
    await chooseMove(d, d.B, 2, 1);
    await waitTurn(d, { fresh: true });
    const size = await stackSize(d.A), n0 = await fixed(d.A), f1 = await both(d);
    t.check('(2) after the Mega turn the master\'s battle scripts stack is within its 8 slots and the lead is the Mega form in both',
      size >= 0 && size <= 8 && f1[0] === `0:${M.into} 3:${MUDKIP}` && f1[1] === f1[0],
      `Mega Evolution offered ${menu}; stack size ${size}; underflows put right ${n0}; field A ${f1[0]}, B ${f1[1]}`);
    const n = await fightToEnd(d, { max: 3000 }); // bound: one level 50 lead each against six level 58-60 Pokémon
    const owA = await inOverworld(d.A), owB = await inOverworld(d.B), sA = await pairState(d.A), sB = await pairState(d.B);
    const rA = await last(d.A), rB = await last(d.B), pA = await party(d.A), pB = await party(d.B);
    t.check('(3) both back in the overworld with the pair closed, the same result (won) and each its own team (A\'s lead in its base form)',
      owA && owB && sA === 'nil' && sB === 'nil' && rA === '1' && rB === '1' && pA === String(M.species) && pB === String(MUDKIP),
      `overworld A ${owA}, B ${owB}; pair A ${sA}, B ${sB}; result A ${rA}, B ${rB} (${n} presses); teams A ${pA}, B ${pB}${rA === '1' && rB === '1' ? '' : '; ' + await d.diag()}`);
  } finally { await d.close(); }
}
