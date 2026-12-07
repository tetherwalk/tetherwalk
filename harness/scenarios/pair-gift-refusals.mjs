// SPDX-License-Identifier: GPL-3.0-or-later

// pair-gift-refusals (.2): what a gift cannot do, refused before anything moves. (1) B's party AND PC are full: A's Pokémon
// is refused; (2) B's items pocket has no room for a Potion: refused; (3) A's last Pokémon able to battle (the other one
// fainted) cannot be given: the native party screen says so and nothing is asked of B. Both end free after each one.
// Invented memory setup (it does not exist in the game): as in pair-trade, plus B with six Pokémon and their 14 PC boxes full
// (copies of their first one), B's items pocket full of 30 other items, A with 3 Potions, and for (3) A's second
// Pokémon fainted.
import { bagCount, bagSlots } from '../lib/game.mjs';
import { K, PLACE, SPECIES } from '../lib/addr.mjs';
import { ITEM, PARTY_COUNT, SHINY, ZIG, FILLER, makeMon, tradeDuo, talk, drive, last, settled, setPocket, setParty, fillPc,
  parties } from './pair-trade.mjs';

export const title = 'refusals before anything moves: party and PC full, items pocket full, the last Pokémon able to battle';
export const unlocked = true;

const FAINTED = makeMon({ pid: 0x0FA1D7ED, ot: 0x51525354, species: SPECIES.MUDKIP, nick: 'ZZZ', otName: 'AL', hp: 0 });

export default async function (t, states) {
  const tw = (n, c, d) => t.check(n, c, d); // PLACE.giftWhy: a check a game's CFRU storage still fails (noted in the place data)
  const d = await tradeDuo(states, [SHINY, ZIG], [2, 3, 4, 5, 6, 7].map((n) => FILLER(n)), async (x) => {
    await setPocket(x.A, [[ITEM.POTION, 3]]);
    // a full items pocket (Emerald 30 slots: Antidote .. White Flute)
    await setPocket(x.B, Array.from({ length: K.BAG_PTR ? bagSlots() : PLACE.bag.pockets.items[1] }, (_, i) => [ITEM.POTION + 1 + (i % 100), 1])); // the items after the Potion (1.9.2's ids too)
    await fillPc(x.B);
  });
  try {
    t.note(`invented setup: both side by side in ${PLACE.trade.where}; B's party, PC and items pocket full, written by the bench`);
    const p0 = await parties(d);
    t.check('setup: B has six Pokémon; A two and 3 Potions, B none', (await d.B.r8(PARTY_COUNT)) === 6 && (await d.A.r8(PARTY_COUNT)) === 2 &&
      (await bagCount(d.A, ITEM.POTION)) === 3 && (await bagCount(d.B, ITEM.POTION)) === 0, 'counts 2 / 6');

    // (1) a Pokémon to a full party and PC
    let started = await talk(d);
    let used = await drive(d, new Map([[d.A, { menu: 1, party: [1] }], [d.B, {}]]));
    let la = await last(d.A), lb = await last(d.B);
    tw('(1) B\'s party and PC are full: the gift is refused, nothing moves, both end free', started && used >= 0 &&
      la.startsWith('I mon full') && lb.startsWith('P mon full') && (await parties(d)).equals(p0), `${used} frames; A ${la}; B ${lb}`);

    // (2) an item to a full pocket
    started = await talk(d);
    used = await drive(d, new Map([[d.A, { menu: 2 }], [d.B, {}]]));
    la = await last(d.A); lb = await last(d.B);
    tw('(2) B\'s items pocket has no room: the Potion is refused, nothing moves, both end free', started && used >= 0 &&
      la.startsWith('I item full') && lb.startsWith('P item full') && (await bagCount(d.A, ITEM.POTION)) === 3 &&
      (await bagCount(d.B, ITEM.POTION)) === 0, `${used} frames; A ${la}; B ${lb}`);

    // (3) the last Pokémon able to battle: A tries it, reads why not, and closes the party screen
    await setParty(d.A, [SHINY, FAINTED]);
    const p1 = await parties(d);
    started = await talk(d);
    used = await drive(d, new Map([[d.A, { menu: 1, party: [0, null] }], [d.B, {}]]));
    la = await last(d.A);
    const lb3 = await last(d.B);
    t.check('(3) A\'s last Pokémon able to battle cannot be given: refused in A\'s party screen, B is never asked, nothing moves',
      started && used >= 0 && la.startsWith('I nil closed') && lb3 === lb && (await parties(d)).equals(p1), `${used} frames; A ${la}; B ${lb3}`);
    const open = await settled(d);
    t.check('no journal left open', open[0] === 0 && open[1] === 0, `committed + doubts: A ${open[0]} B ${open[1]}`);
  } finally { await d.close(); }
}
