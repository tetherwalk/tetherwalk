// SPDX-License-Identifier: GPL-3.0-or-later

// pair-trade-evolution (.2): trade evolutions with the native scene in the receiver's game. First trade: A's Kadabra (evolves by trade
// alone) for B's Onix holding a Metal Coat (evolves by trade with that item, which it uses up): B gets an Alakazam and A a
// Steelix with no item, the rest of each Pokémon as it was, both in the Pokédex. Second trade: A's Kadabra holding an
// Everstone for B's Scyther with no item: neither evolves and both arrive byte for byte.
// Invented memory setup (it does not exist in the game): as in pair-trade, both in the Cutter's house with two Pokémon each built by the bench.
import { dexOwned, dexT, nationalOf } from '../lib/game.mjs';
import { ITEM, PARTY_COUNT, makeMon, readMon, sameMon, diffMon, hexOf, tradeDuo, talk, drive, last, settled } from './pair-trade.mjs';
import { PLACE, REC } from '../lib/addr.mjs';

export const title = 'trade evolutions: plain and with a held item (native scene, item used up), and the Everstone that stops one';
export const unlocked = true;

const SP = { KADABRA: 64, ALAKAZAM: 65, MACHOKE: 67, ONIX: 95, SCYTHER: 123, STEELIX: 208 };
// the Everstone's trade evolver: Kadabra in the vanilla games; on the expansion a Machoke, since 1.9.2 lets Kadabra evolve through
// an Everstone (P_KADABRA_EVERSTONE GEN_LATEST, include/config/pokemon.h: the Gen 4 rule; the bench saw it evolve on an expansion hack)
// A game whose evolution lists differ names its own in PLACE.tradeEvo: plain = the trade-alone
// evolver, stay = the Everstone's, held = false when no species evolves by trade with a held item (the Onix keeps its Metal Coat)
const TE = PLACE.tradeEvo ?? {};
const PLAIN = TE.plain ?? { from: SP.KADABRA, to: SP.ALAKAZAM, name: 'Kadabra', into: 'Alakazam' };
const HELD = TE.held ?? true;
const STAY = TE.stay ?? (REC.engine === 'expansion' ? { species: SP.MACHOKE, name: 'Machoke' } : { species: SP.KADABRA, name: 'Kadabra' });
const KADABRA = makeMon({ pid: 0x40404040, ot: 0x51525354, species: PLAIN.from, nick: 'Kad', otName: 'AL', level: 14 });
const KADABRA_EV = makeMon({ pid: 0x40404041, ot: 0x51525354, species: STAY.species, item: ITEM.EVERSTONE, nick: 'Stay', otName: 'AL', level: 14 });
// level 11 (1400 EXP, Onix grows medium fast): Steelix learns no move there in either game (FireRed's learns Rock Throw at 12,
// Emerald's at 13), so the evolution keeps the moves
const ONIX = makeMon({ pid: 0x60606060, ot: 0x2B67D41C, species: SP.ONIX, item: ITEM.METAL_COAT, nick: 'Rocky', otName: 'CB', level: 11, exp: 1400 });
const SCYTHER = makeMon({ pid: 0x60606061, ot: 0x2B67D41C, species: SP.SCYTHER, nick: 'Blade', otName: 'CB', level: 12 });

// The same Pokémon after evolving: only the species, the held item when it is used up, friendship (the trade), what the game
// recalculates from the experience (level and stats) and a move the evolution teaches natively into an empty slot (1.9.2's
// Alakazam learns Kinesis on evolving) may change
function evolved(got, sent, species, itemUsed) {
  const allowed = new Set(['d0', 'd1', 'd9', ...(itemUsed ? ['d2', 'd3'] : [])]);
  for (let i = 0; i < 4; i++) if (sent.plain.readUInt16LE(12 + i * 2) === 0) for (const b of [12 + i * 2, 13 + i * 2, 20 + i]) allowed.add(`d${b}`);
  for (let i = 84; i < 100; i++) if (i !== 85) allowed.add(`r${i}`);
  const diff = diffMon(got, sent);
  const bad = diff === 'same' ? [] : diff.split(' ').filter((x) => !allowed.has(x.split(':')[0]));
  return got.species === species && (!itemUsed || got.item === 0) && got.raw[85] === 0xff && bad.length === 0;
}

export default async function (t, states) {
  // (tradeWhy removed)
  const d = await tradeDuo(states, [KADABRA, KADABRA_EV], [ONIX, SCYTHER]);
  try {
    t.note(`invented setup: both side by side in ${PLACE.trade.where}, two Pokémon each built by the bench, B with their own trainer`);
    if (PLACE.trade.national) {
      await d.A.lua('coop.client.pair.rules = { national_dex = true }');
      const on = await d.until(async () => (await d.B.lua('return tostring(coop.client:_rules().national_dex)')) === 'true', { max: 600 });
      await d.step(120);
      t.note(`invented setup: the National Pokédex on in both games (the host's national_dex rule; reached B: ${on >= 0})`);
    }
    const sent = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.check(`setup: A has a ${PLAIN.name} and a ${STAY.name} with an Everstone, B an Onix with a Metal Coat and a Scyther`,
      (await d.A.r8(PARTY_COUNT)) === 2 && (await d.B.r8(PARTY_COUNT)) === 2 && sent[1].item === ITEM.METAL_COAT, `${hexOf(sent[0])}; ${hexOf(sent[1])}`);
    // the Pokédex by the game's own numbers (an expansion hack has its own: nationalOf)
    const no = [await nationalOf(d.A, SP.STEELIX), await nationalOf(d.B, PLAIN.to)];
    const dex0 = [HELD ? await dexOwned(d.A, no[0]) : 0, await dexOwned(d.B, no[1])];

    let started = await talk(d);
    let used = await drive(d, new Map([[d.A, { menu: 0, party: [0], ask: [true] }], [d.B, { ask: [true], party: [0] }]]), { max: 9000 });
    const got = [await readMon(d.A, 0), await readMon(d.B, 0)];
    t.check('first trade: both go through the native scene and its evolution and end free in the world',
      started && used >= 0, `start ${started}, ${used} frames; A ${await last(d.A)}; B ${await last(d.B)}`);
    t.check(`B's ${PLAIN.name} evolves into ${PLAIN.into} on arrival (trade alone), the rest of it as it was`,
      evolved(got[1], sent[0], PLAIN.to, false), `B slot 0: ${hexOf(got[1])}; ${diffMon(got[1], sent[0])}`);
    if (HELD) {
      t.check('A\'s Onix evolves into Steelix with its Metal Coat used up, the rest of it as it was',
        evolved(got[0], sent[1], SP.STEELIX, true), `A slot 0: ${hexOf(got[0])}; ${diffMon(got[0], sent[1])}`);
    } else {
      t.check(`A's Onix keeps its Metal Coat and does not evolve: ${TE.heldWhy}; A gets it byte for byte`,
        sameMon(got[0], sent[1]) && got[0].species === SP.ONIX && got[0].item === ITEM.METAL_COAT, `A slot 0: ${hexOf(got[0])}; ${diffMon(got[0], sent[1])}`);
    }
    dexT(t, HELD ? 'the evolved forms in each receiver\'s Pokédex' : `the ${PLAIN.into} in B's Pokédex`, dex0[0] === 0 && dex0[1] === 0 &&
      (!HELD || (await dexOwned(d.A, no[0])) === 1) && (await dexOwned(d.B, no[1])) === 1, `before A ${dex0[0]} B ${dex0[1]} (numbers ${no.join(', ')})`);

    const sent2 = [await readMon(d.A, 1), await readMon(d.B, 1)];
    started = await talk(d);
    used = await drive(d, new Map([[d.A, { menu: 0, party: [1], ask: [true] }], [d.B, { ask: [true], party: [1] }]]), { max: 9000 });
    const got2 = [await readMon(d.A, 1), await readMon(d.B, 1)];
    t.check('second trade: completes and both end free in the world', started && used >= 0,
      `start ${started}, ${used} frames; A ${await last(d.A)}; B ${await last(d.B)}`);
    t.check(`the ${STAY.name} holding an Everstone does not evolve: B gets it byte for byte, Everstone included`,
      sameMon(got2[1], sent2[0]) && got2[1].species === STAY.species && got2[1].item === ITEM.EVERSTONE, `B slot 1: ${hexOf(got2[1])}; ${diffMon(got2[1], sent2[0])}`);
    t.check('the Scyther with no item does not evolve: A gets it byte for byte',
      sameMon(got2[0], sent2[1]) && got2[0].species === SP.SCYTHER, `A slot 1: ${hexOf(got2[0])}; ${diffMon(got2[0], sent2[1])}`);
    const open = await settled(d);
    t.check('journals closed in both', open[0] === 0 && open[1] === 0, `committed + doubts: A ${open[0]} B ${open[1]}`);
  } finally { await d.close(); }
}
