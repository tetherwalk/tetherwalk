// SPDX-License-Identifier: GPL-3.0-or-later

// final-duel-settings: final_duel and final_duel_first_double proven by what the two connected champions are offered and
// by the battle the game starts. (1) final_duel: talking to the partner in the home town, the menu has Final Duel by
// default (5 entries) and does not with the option off (4). (2) final_duel_first_double: by default the first duel starts
// as a double although none was picked; with the option off the single picked is the battle that starts.
// Invented memory setup: two champions with two Pokemon each in the home town.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { givePokemon, setFlag, flag, inOverworld } from '../lib/game.mjs';
import { synced, lua, tap } from './joint-save.mjs';
import { talk, step, drive, UI } from './pair-trade.mjs';
import { FLAG_SYS_GAME_CLEAR, BT, STRONG, WEAK, noHint } from './final-duel-link-battle.mjs';
import { setRule } from './wild-tables-settings.mjs';
import { A, REC } from '../lib/addr.mjs';

export const unlocked = true;
export const title = 'final_duel off: no invitation; final_duel_first_double off: the first duel can be a single';
export const skip = () => (REC.lacks.includes('final_duel') ? `the Final Duel is not offered on ${REC.id} (lua/data/roms.lua lacks)` : null);

const battling = async (d) => !(await inOverworld(d.A)) || !(await inOverworld(d.B));

async function champions(states, rules) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    for (const [e, mon] of [[d.A, STRONG], [d.B, WEAK]]) for (let slot = 0; slot < 2; slot++) await givePokemon(e, { species: 277 + slot, ...mon, slot, count: 2 });
    await d.connect();
    await d.walk(d.B, 'RIGHT', 1);
    if ((await d.until(() => synced(d), { max: 600 })) < 0) throw new Error('not synced');
    for (const [k, v] of Object.entries(rules)) await setRule(d.A, k, v);
    for (const e of [d.A, d.B]) await noHint(e);
    for (const e of [d.A, d.B]) await setFlag(e, FLAG_SYS_GAME_CLEAR);
    await d.until(async () => (await flag(d.B, FLAG_SYS_GAME_CLEAR)) === 1, { max: 600 });
    await d.step(120);
  } catch (x) { await d.close(); throw x; }
  return d;
}
// A talks to B; the number of entries of the menu it opens
async function menu(d) {
  await talk(d, d.A, 'RIGHT');
  await d.until(async () => (await step(d.A))?.ui === UI.MENU, { max: 600 });
  return lua(d.A, 'coop.client.trade.s and coop.client.trade.s.y and coop.client.trade.s.y.arg');
}

export default async function (t, states) {
  for (const [value, entries] of [[null, '5'], [false, '4']]) {
    const d = await champions(states, value === null ? {} : { final_duel: value });
    try {
      const got = await menu(d);
      t.check(`(1) final_duel ${value === null ? 'on (default): two champions get the invitation' : 'off: no invitation'} (${entries} menu entries)`,
        got === entries, `menu entries ${got}`);
    } finally { await d.close(); }
  }
  for (const value of [null, false]) {
    const d = await champions(states, value === null ? {} : { final_duel_first_double: value });
    try {
      await menu(d);
      // DUEL, then "single" when asked
      await drive(d, new Map([[d.A, { menu: [3, 0] }], [d.B, { ask: [true], menu: [0] }]]), { stop: () => battling(d) });
      await d.step(240);
      const type = await d.A.r32(A.gBattleTypeFlags);
      const double = (type & BT.DOUBLE) !== 0;
      t.check(`(2) final_duel_first_double ${value === null ? 'on (default): the first duel is a double' : 'off: the single picked is what starts'}`,
        (type & BT.LINK) !== 0 && double === (value === null), `battle type 0x${type.toString(16)}`);
      await tap(d, d.A, KEY.B);
    } finally { await d.close(); }
  }
}
