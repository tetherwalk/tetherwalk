// SPDX-License-Identifier: GPL-3.0-or-later

// poison-whiteout-permadeath: permadeath and lives, A's only Pokémon faints of field poison. The whiteout heals it before the
// player is free again: it still counts as fallen (marked, kept because the party needs one) and costs a life. Invented memory
// setup: A with a 1 HP poisoned Pokémon, B with a healthy one, both in the start town.
import { Duo } from '../lib/duo.mjs';
import { REC } from '../lib/addr.mjs';
import { givePokemon, pos, posStr, A, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { route101Done } from './wild-pair-battle.mjs';
import { settle } from './all-fainted-no-battle.mjs';
import { rule, state, fmt, SP } from './soul-link-pair-catch.mjs';

export const title = 'field poison: the last Pokémon that faints of it stays fallen after the whiteout';
export const unlocked = true;

export default async function (t, states) {
  // Radical Red 4.1: field poison leaves the Pokémon at 1 HP (seen on the bench), so nothing can die of it
  if (REC.id === 'rr41') { t.note('not applicable: field poison faints nobody on this game'); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const { A: a } = d;
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(a, strong(SP[0], mv));
    await givePokemon(d.B, strong(SP[2], mv));
    for (const e of d.all) await route101Done(e);
    await rule(d, 'permadeath', true);
    await rule(d, 'lives', 3);
    await d.step(300);
    await a.w16(PLAYER_PARTY + MON.hp, 1);
    await a.w32(PLAYER_PARTY + MON.status, 8); // poisoned
    const before = await pos(a), from = await state(a);
    t.note(`invented setup: A with one Pokémon, 1 HP and poisoned, at ${posStr(before)}; rules permadeath and 3 lives`);
    let fainted = false;
    for (let i = 0; i < 12 && !fainted; i++) {
      await d.walk(a, i % 2 ? 'LEFT' : 'RIGHT', 1);
      const hp = await a.r16(PLAYER_PARTY + MON.hp);
      fainted = hp === 0 || (await a.r8(A.sLockFieldControls)) === 1;
    }
    const s = await settle(d, a);
    await d.step(600);
    const after = await state(a), at = await pos(a);
    const lives = await a.lua('local c = coop.client.challenge return c:fallen_count() .. " fallen, lives " .. tostring(c.lives)');
    t.check('A\'s Pokémon fainted of the poison and the game whited out (healed, elsewhere)', fainted && s.busy && after[0].hp > 0
      && posStr(at) !== posStr(before), `${posStr(before)} -> ${posStr(at)}; ${fmt(from)} -> ${fmt(after)}; ${s.rounds} rounds`);
    t.check('it stays fallen after the heal: marked, one life lost', after.length === 1 && after[0].marked && lives === '1 fallen, lives 2',
      `${fmt(after)}; ${lives}`);
    const b = await state(d.B);
    t.check('B\'s Pokémon is untouched', b.length === 1 && !b[0].marked && b[0].hp > 0, fmt(b));
  } finally { await d.close(); }
}
