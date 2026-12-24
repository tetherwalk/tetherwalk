// SPDX-License-Identifier: GPL-3.0-or-later

// permadeath-boxes-full: permadeath with no free box slot. The fallen Pokémon cannot be put away, so it stays in the party: it
// must still count as fallen after a heal, and go to the box as soon as one slot is free. Invented memory setup: A with two
// Pokémon, the box slots filled with copies of the second one, the first one's HP written to 0 and later to its maximum (the heal).
import { Duo } from '../lib/duo.mjs';
import { givePokemon, MON, PLAYER_PARTY } from '../lib/game.mjs';
import { strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { rule, state, fmt, SP } from './soul-link-pair-catch.mjs';

export const title = 'permadeath with every box full: the fallen Pokémon stays fallen after a heal, and is boxed once there is room';
export const unlocked = true;

const CH = 'local c, M = coop.client.challenge, require("lib.challenge") local m, base = c.mem, c.mem.read32(M.STORAGE_PTR) + 4 local n = M.BOXES * M.SLOTS ';
// every slot of every box holds a copy of party slot 1
const fill = (e) => e.lua(`${CH} local src = ${PLAYER_PARTY + MON.bytes}
  for i = 0, n - 1 do for k = 0, M.BOX_MON - 4, 4 do m.write32(base + i * M.BOX_MON + k, m.read32(src + k)) end end
  return tostring(c:_free_slot())`);
const empty = (e) => e.lua(`${CH} for k = 0, M.BOX_MON - 4, 4 do m.write32(base + (n - 1) * M.BOX_MON + k, 0) end return tostring(c:_free_slot() ~= nil)`);
const boxed = (e) => e.lua(`${CH} local a = base + (n - 1) * M.BOX_MON local mon = require("lib.mon") return tostring(mon.has_at(m, a) and mon.marked_at(m, a))`);

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const { A: a } = d;
    await d.connect();
    const mv = [[GROWL, 40], [TACKLE, 35]];
    await givePokemon(a, strong(SP[0], mv, { slot: 0, count: 2 }));
    await givePokemon(a, strong(SP[1], mv, { slot: 1, count: 2 }));
    await givePokemon(d.B, strong(SP[2], mv));
    // two personalities (the rules know a Pokémon by it): the same multiple of 24 in both words keeps the data readable
    for (const at of [0, 4]) await a.w32(PLAYER_PARTY + MON.bytes + at, 24);
    await d.step(60);
    const free = await fill(a);
    await rule(d, 'permadeath', true);
    await d.step(300);
    const from = await state(a);
    t.check('setup: A holds two living Pokémon and no box slot is free', free === 'nil' && from.length === 2 && from.every((p) => p.hp > 0 && !p.marked), `${fmt(from)}; free slot ${free}`);
    const max = await a.r16(PLAYER_PARTY + MON.hp);
    await a.w16(PLAYER_PARTY + MON.hp, 0);
    await d.step(300);
    const fell = await state(a);
    t.check('A\'s first Pokémon falls: it stays in the party, marked', fell.length === 2 && fell[0].marked && !fell[1].marked, fmt(fell));
    await a.w16(PLAYER_PARTY + MON.hp, max);
    await d.step(600);
    const healed = await state(a);
    t.check('healed, it still counts as fallen; the other one does not', healed.length === 2 && healed[0].marked && healed[0].hp > 0 && !healed[1].marked, fmt(healed));
    const room = await empty(a);
    const f = await d.until(async () => (await state(a)).length === 1, { max: 900 });
    const after = await state(a);
    t.check('with one slot free it goes to the box, marked, and A keeps the living one', room === 'true' && f >= 0 && after.length === 1 && after[0].sp === from[1].sp
      && !after[0].marked && (await boxed(a)) === 'true', `${fmt(after)}; in the box ${await boxed(a)}`);
    const b = await state(d.B);
    t.check('B\'s Pokémon is untouched', b.length === 1 && !b[0].marked && b[0].hp > 0, fmt(b));
  } finally { await d.close(); }
}
