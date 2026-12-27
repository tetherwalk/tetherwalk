// SPDX-License-Identifier: GPL-3.0-or-later

// checkpoint-after-death: Soul Link + permadeath. The pair saves a joint checkpoint, A's Pokémon dies (B's one met in the same
// area falls with it), then both load the checkpoint: the death never happened, so nobody is buried for it, in either game.
// Invented memory setup: two Pokémon each, the first of both met in the same map section, the second ones in others; the death
// is A's first Pokémon set to 0 HP in the field. Where the PC is packed (Radical Red) the fallen stays in the party, marked and
// at 0 HP. Each Pokémon gets a personality of its own: the mod knows them by it.
import { Duo } from '../lib/duo.mjs';
import { MON, PLAYER_PARTY } from '../lib/game.mjs';
import { synced, lua } from './joint-save.mjs';
import { PLACE } from '../lib/addr.mjs';
import { rule, give, state, fmt, SP } from './soul-link-pair-catch.mjs';

export const title = 'a checkpoint from before a death: after loading it nobody is buried';
export const unlocked = true;

const slot = async (e) => e.lua('local c = coop.client; local p = c.cp and c.cp_pair and c.cp.idx.pairs[c.cp_pair] local s = p and p.slots["1"] return s and s.id or ""');
const whole = (p) => p.length === 2 && p.every((m) => !m.marked && m.hp > 0);
const down = (p) => (PLACE.pc ? p.length === 2 && p[0].marked && p[0].hp === 0 && !p[1].marked && p[1].hp > 0 : p.length === 1 && !p[0].marked);
const quiet = async (d) => (await synced(d)) && (await lua(d.A, 'coop.client.cp_expect')) === 'nil' && (await lua(d.B, 'coop.client.cp_expect')) === 'nil';

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    const { A: a, B: b } = d;
    await d.connect();
    await d.until(() => synced(d), { max: 600 });
    await give(a, SP[0], 0, 2, 0x10); await give(a, SP[1], 1, 2, 0x20);
    await give(b, SP[2], 0, 2, 0x10); await give(b, SP[1], 1, 2, 0x21);
    for (const [i, e] of [a, b].entries()) for (const slot of [0, 1]) {
      const at = PLAYER_PARTY + slot * MON.bytes, id = 24 * (10 + 2 * i + slot); // the same trainer id keeps the data's key at 0, a multiple of 24 its order
      await e.w32(at, id);
      if (!PLACE.pc) await e.w32(at + 4, id);
    }
    await rule(d, 'soul_link', true);
    await d.step(600);
    await d.until(() => quiet(d), { max: 1200 });
    t.note('invented setup: each with two level 50 Pokémon; the first of both met in section 0x10, the second in 0x20 and 0x21');
    const ok = await lua(a, 'coop.cp_save(1)');
    const saved = await d.until(async () => (await slot(a)) !== '' && (await slot(a)) === (await slot(b)), { max: 900 });
    const id = await slot(a);
    t.check('the pair saves the checkpoint before the death', ok === 'true' && saved >= 0, `cp_save ${ok}, ${id}`);
    await d.until(() => quiet(d), { max: 600 });

    await a.w16(PLAYER_PARTY + MON.hp, 0);
    const died = await d.until(async () => down(await state(a)) && down(await state(b)), { max: 1800 });
    t.check(`the death: A's Pokémon ${PLACE.pc ? 'stays in the party, marked' : 'goes to the box'}, and B's linked one with it; the other two live`, died >= 0, `A ${fmt(await state(a))}; B ${fmt(await state(b))}`);
    await d.step(300);

    const loaded = await lua(a, `coop.cp_load("${id}")`);
    const back = await d.until(async () => whole(await state(a)) && whole(await state(b)) && (await quiet(d)), { max: 2400 });
    await d.step(900);
    const sa = await state(a), sb = await state(b);
    t.check('both load the older checkpoint and A\'s party is whole: nobody buried for the undone death', loaded === 'true' && back >= 0 && whole(sa),
      `cp_load ${loaded}, ${back} frames; A ${fmt(sa)}`);
    t.check('B\'s linked Pokémon stays in its party too', whole(sb), `B ${fmt(sb)}`);
  } finally { await d.close(); }
}
