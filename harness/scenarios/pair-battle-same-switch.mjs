// SPDX-License-Identifier: GPL-3.0-or-later

// pair-battle-same-switch: both players switch to the same Pokémon on one turn. The team of 6 is shared, so only one of the
// two choices can stand: the later one is undone (patches/coop_battle_sync.h, same_switch) and that player is back at the
// action menu. They are told why. B opens its party screen before A has chosen (its screen cannot refuse the pick yet), A
// takes the reserve, then B picks the same one.
// Invented memory setup: each player's Pokémon (givePokemon), A's second one nicknamed TWIN.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, givePokemon, PLAYER_PARTY, MON } from '../lib/game.mjs';
import { PLACE, SPECIES } from '../lib/addr.mjs';
import { msgRe } from '../lib/msg.mjs';
import { ACTION_CURSOR, CB2_PARTY_MENU, GROWL, TACKLE, strong, field, both, tap, waitTurn, startBattle, pickInMenu, chooseSwitch, fightToEnd, last } from './pair-battle-switches.mjs';

export const title = 'shared team of 6: both pick the same reserve Pokémon, the later one is told why they choose again';
export const unlocked = true;

const { TREECKO, GROVYLE, MUDKIP, MARSHTOMP } = SPECIES;
const TWIN = [0xCE, 0xD1, 0xC3, 0xC8, 0xFF]; // the game's charset
const TOLD = new RegExp(`(?=.*TWIN)${msgRe('note.switch_taken').source}`); // in the ROM's language

async function openParty(d, e, b) {
  const c = await e.r8(ACTION_CURSOR + b);
  if (c & 1) await tap(d, e, KEY.LEFT);
  if (!(c & 2)) await tap(d, e, KEY.DOWN);
  await tap(d, e, KEY.A, 20);
  return d.until(async () => (await e.r32(A.gMain + 4)) === CB2_PARTY_MENU, { max: 600 });
}

export default async function (t, states) {
  if (PLACE.pairWhy || PLACE.poolWhy) { t.note(`not on this game yet: ${PLACE.pairWhy ?? PLACE.poolWhy}`); return; }
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(d.A, strong(TREECKO, mv, { slot: 0, count: 2 })); await givePokemon(d.A, strong(GROVYLE, mv, { slot: 1, count: 2 }));
    for (let i = 0; i < TWIN.length; i++) await d.A.w8(PLAYER_PARTY + MON.bytes + 8 + i, TWIN[i]);
    await givePokemon(d.B, strong(MUDKIP, mv, { slot: 0, count: 2 })); await givePokemon(d.B, strong(MARSHTOMP, mv, { slot: 1, count: 2 }));
    t.note('invented setup: A with Treecko and Grovyle (nicknamed TWIN), B with Mudkip and Marshtomp, level 50');
    const ok = await startBattle(d);
    const f0 = await both(d);
    t.check('in the battle together', ok && f0[1] === f0[0], `A ${f0[0]}, B ${f0[1]}`);
    await d.until(async () => ((await d.B.r32(A.gBattleControllerExecFlags)) & 0x40) !== 0, { max: 900 });
    await d.step(60);
    const opened = await openParty(d, d.B, 2);
    const a = await chooseSwitch(d, d.A, 0, GROVYLE);
    await d.step(120);
    const b = await pickInMenu(d, d.B, GROVYLE);
    const told = await d.until(async () => d.B.hasLog(TOLD), { max: 1200 });
    t.check('both picked TWIN: B, the later one, is told why it has to choose again; A is told nothing',
      opened >= 0 && a.found && b.found && told >= 0 && !d.A.hasLog(TOLD), `B's screen ${opened >= 0}; A ${JSON.stringify(a)}, B ${JSON.stringify(b)}; told ${told >= 0}, A told ${d.A.hasLog(TOLD)}`);
    // B chooses again, another one: the turn runs with both switches
    await d.step(120);
    const b2 = await chooseSwitch(d, d.B, 2, MARSHTOMP);
    await waitTurn(d, { fresh: true });
    const f = await both(d);
    t.check('B chooses again and both switches happen, the same in both games',
      b2.found && f[0] === `1:${GROVYLE} 4:${MARSHTOMP}` && f[1] === f[0], `menu ${JSON.stringify(b2)}; A ${f[0]}, B ${f[1]}; ${await field(d.A)}`);
    const n = await fightToEnd(d, { max: PLACE.fightMax ?? 1500 });
    t.check('the battle ends in both', (await last(d.A)) === '1' && (await last(d.B)) === '1', `${n} presses; A ${await last(d.A)}, B ${await last(d.B)}`);
    t.check('nobody was told anything else about a choice', d.B.logs.filter((l) => TOLD.test(l)).length === 1, `${d.B.logs.filter((l) => TOLD.test(l)).length}`);
  } finally { await d.close(); }
}
