// SPDX-License-Identifier: GPL-3.0-or-later

// permadeath-packed-pc: permadeath on a game whose PC is not made of BoxPokemon (Radical Red). The mod does not write those boxes: the
// fallen Pokémon stays in the party at 0 HP, a heal does not bring it back, and no byte of the PC changes. Invented memory setup: A
// with two Pokémon, the first one's HP written to 0 and later to its maximum (the heal).
import { Duo } from '../lib/duo.mjs';
import { givePokemon, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { PLACE } from '../lib/addr.mjs';
import { strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { rule, state, fmt, SP } from './soul-link-pair-catch.mjs';

export const title = 'permadeath on a packed PC: the fallen Pokémon stays in the party at 0 HP, also after a heal, and the PC is not touched';
export const unlocked = true;

// a sum over every box of the pointer table, and over what the vanilla layout would have covered from gPokemonStoragePtr
const sums = (e) => e.lua(`local m, M = coop.client.challenge.mem, require("lib.challenge")
  local function sum(a, n) local s = 0 for k = 0, n - 4, 4 do s = (s * 31 + m.read32(a + k)) & 0xFFFFFFFF end return s end
  local out = { sum(m.read32(M.STORAGE_PTR), 14 * 30 * 80 + 4) }
  for b = 0, ${PLACE.pc?.boxes ?? 0} - 1 do out[#out + 1] = sum(m.read32(${PLACE.pc?.table ?? 0} + b * 4), ${(PLACE.pc?.slots ?? 0) * (PLACE.pc?.size ?? 0)}) end
  return table.concat(out, ",")`);

export default async function (t, states) {
  if (!PLACE.pc) { t.note('not applicable: this game keeps BoxPokemon in its PC (permadeath-boxes-full)'); return; }
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const { A: a } = d;
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(a, strong(SP[0], mv, { slot: 0, count: 2 }));
    await givePokemon(a, strong(SP[1], mv, { slot: 1, count: 2 }));
    await givePokemon(d.B, strong(SP[2], mv));
    for (const at of [0, 4]) await a.w32(PLAYER_PARTY + MON.bytes + at, 24); // two personalities: the rules know a Pokémon by it
    await d.step(60);
    await rule(d, 'permadeath', true);
    await d.step(300);
    const from = await state(a);
    const before = await sums(a);
    t.check('setup: A holds two living Pokémon', from.length === 2 && from.every((p) => p.hp > 0 && !p.marked), fmt(from));
    const max = await a.r16(PLAYER_PARTY + MON.hp);
    await a.w16(PLAYER_PARTY + MON.hp, 0);
    await d.step(300);
    const fell = await state(a);
    t.check('A\'s first Pokémon falls: it stays in the party, marked', fell.length === 2 && fell[0].marked && fell[0].hp === 0 && !fell[1].marked, fmt(fell));
    await a.w16(PLAYER_PARTY + MON.hp, max);
    await d.step(300);
    const healed = await state(a);
    t.check('healed, it goes back to 0 HP; the other one is untouched', healed.length === 2 && healed[0].hp === 0 && healed[1].hp > 0 && !healed[1].marked, fmt(healed));
    const after = await sums(a);
    t.check('no byte of the PC changed', before === after, before === after ? '' : `${before} -> ${after}`);
  } finally { await d.close(); }
}
