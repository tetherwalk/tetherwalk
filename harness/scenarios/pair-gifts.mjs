// SPDX-License-Identifier: GPL-3.0-or-later

// pair-gifts (.2): gifts between the players. A gives (1) a Zigzagoon, which arrives in B's party byte for byte; (2) an
// Egg, which goes to B's PC because their party is now full, byte for byte (an Egg keeps its hatch counter and is not
// registered in the Pokédex); (3) a Potion from the native bag, one unit: A has one less and B one more.
// FireRed only (its TMs and berries are in the TM Case and the Berry Pouch, two screens of their own that the bag opens and that
// return to the Pokemon Storage PC: the stub's tr_bag_pc sends them back to the trade): (4) a TM chosen in the TM Case;
// (5) the Berry Pouch closed with B (back to the bag, which now returns to the PC as well), then a Potion from the Items pocket.
// Invented memory setup (it does not exist in the game): as in pair-trade, plus B with five Pokémon and the items pocket of both
// written by the bench (A: 3 Potions; B: empty; on FireRed A also has the TM Case, the Berry Pouch, TM01 and a Cheri Berry).
import { bagCount, dexOwned, dexT, nationalOf } from '../lib/game.mjs';
import { PLACE, K, SPECIES } from '../lib/addr.mjs';
import { KEY } from '../lib/emu.mjs';
import { ITEM, PARTY_COUNT, SHINY, ZIG, FILLER, makeMon, readMon, sameMon, diffMon, hexOf, tradeDuo, talk, drive, last, settled,
  setPocket, inPc, pcSame } from './pair-trade.mjs';

export const title = 'gifts between the players: a Pokémon to the party, an Egg to the PC, an item from the bag';
export const unlocked = true;

const WURMPLE = SPECIES.WURMPLE, TM01 = K.ITEM_TM01 ?? 289, CHERI = K.ITEM_CHERI_BERRY ?? 133;
const EGG = makeMon({ pid: 0x0E660E66, ot: 0x51525354, species: WURMPLE, friendship: 20, egg: true, nick: 'EGG', otName: 'AL',
  level: 1, hp: 11, moves: [[33, 35], [81, 40]] });

export default async function (t, states) {
  const tw = (n, c, d) => t.check(n, c, d); // PLACE.giftWhy: a check a game's CFRU storage still fails (noted in the place data)
  const d = await tradeDuo(states, [SHINY, ZIG, EGG], [2, 3, 4, 5, 6].map((n) => FILLER(n)), async (x) => {
    await setPocket(x.A, [[ITEM.POTION, 3]]);
    await setPocket(x.B, []);
    if (PLACE.bag.cases) {
      await setPocket(x.A, [[PLACE.bag.cases.tm, 1], [PLACE.bag.cases.berry, 1]], 'key');
      await setPocket(x.A, [[TM01, 1]], 'tms');
      await setPocket(x.A, [[CHERI, 1]], 'berries');
    }
  });
  try {
    t.note(`invented setup: both side by side in ${PLACE.trade.where}, the parties and items pockets written by the bench`);
    const zig = await readMon(d.A, 1), egg = await readMon(d.A, 2);
    t.check('setup: A has a Zigzagoon, an Egg and 3 Potions; B five Pokémon and no Potion',
      (await d.A.r8(PARTY_COUNT)) === 3 && (await d.B.r8(PARTY_COUNT)) === 5 && (await bagCount(d.A, ITEM.POTION)) === 3 &&
      (await bagCount(d.B, ITEM.POTION)) === 0, `${hexOf(zig)}; egg ${hexOf(egg)}`);
    // B's Pokédex by the game's own numbers (an expansion hack has its own: nationalOf)
    const ZIG_NO = await nationalOf(d.B, SPECIES.ZIGZAGOON), WURMPLE_NAT = await nationalOf(d.B, WURMPLE);
    const dex0 = [await dexOwned(d.B, ZIG_NO), await dexOwned(d.B, WURMPLE_NAT)];

    // (1) a Pokémon: "Give Pokémon", A's party slot 1; B accepts
    let started = await talk(d);
    let used = await drive(d, new Map([[d.A, { menu: 1, party: [1] }], [d.B, { ask: [true] }]]));
    const got = await readMon(d.B, 5);
    t.check('(1) the gift completes and both end free in the world', started && used >= 0,
      `start ${started}, ${used} frames; A ${await last(d.A)}; B ${await last(d.B)}`);
    tw('(1) the Zigzagoon arrives in B\'s party byte for byte and leaves A\'s',
      sameMon(got, zig) && (await d.B.r8(PARTY_COUNT)) === 6 && (await d.A.r8(PARTY_COUNT)) === 2 && (await readMon(d.A, 1)).pid === egg.pid,
      `B slot 5: ${hexOf(got)}; ${diffMon(got, zig)}; counts A ${await d.A.r8(PARTY_COUNT)} B ${await d.B.r8(PARTY_COUNT)}`);
    dexT(t, '(1) in B\'s Pokédex', dex0[0] === 0 && (await dexOwned(d.B, ZIG_NO)) === 1, `before ${dex0[0]}`);

    // (2) an Egg, with B's party full: to their PC
    started = await talk(d);
    used = await drive(d, new Map([[d.A, { menu: 1, party: [1] }], [d.B, { ask: [true] }]]));
    const box = await inPc(d.B, egg.pid);
    t.check('(2) the Egg is given (eggs can be) and both end free in the world', started && used >= 0,
      `start ${started}, ${used} frames; A ${await last(d.A)}; B ${await last(d.B)}`);
    t.check('(2) B\'s party is full, so it goes to their PC byte for byte (hatch counter kept), and it leaves A\'s party',
      pcSame(box, egg) && (await d.B.r8(PARTY_COUNT)) === 6 && (await d.A.r8(PARTY_COUNT)) === 1,
      `in B's PC: ${box ? [...box].map((v, i) => (v !== egg.raw[i] ? `r${i}:${egg.raw[i]}>${v}` : '')).filter(Boolean).join(' ') || 'same' : 'no'}; counts A ${await d.A.r8(PARTY_COUNT)} B ${await d.B.r8(PARTY_COUNT)}`);
    // after a cut or a checkpoint the mod asks the game itself who has the Pokémon: a gift that is in the PC must be found there
    const finds = (e) => e.lua(`local raw = ("${egg.raw.toString('hex')}"):gsub("..", function(h) return string.char(tonumber(h, 16)) end)
      return tostring(coop.client.trade:_in_pc(raw))`);
    const seen = [await finds(d.A), await finds(d.B)];
    t.check('(2) the mod finds the Egg in B\'s PC, and not in A\'s', seen.join() === 'false,true', `A ${seen[0]}, B ${seen[1]}`);
    dexT(t, '(2) an Egg is not registered in the Pokédex', dex0[1] === 0 && (await dexOwned(d.B, WURMPLE_NAT)) === 0, 'Wurmple not owned');

    // (3) an item: "Give item", the native bag (first item: the Potion)
    started = await talk(d);
    used = await drive(d, new Map([[d.A, { menu: 2 }], [d.B, { ask: [true] }]]));
    const n = [await bagCount(d.A, ITEM.POTION), await bagCount(d.B, ITEM.POTION)];
    t.check('(3) the item gift completes and both end free in the world', started && used >= 0,
      `start ${started}, ${used} frames; A ${await last(d.A)}; B ${await last(d.B)}`);
    t.check('(3) one Potion moves: A 3 -> 2, B 0 -> 1', n[0] === 2 && n[1] === 1, `A ${n[0]} B ${n[1]}`);

    if (PLACE.bag.cases) {
      // (4) the Key Items pocket (RIGHT), the TM Case (A), TM01 (A): the TM Case returns to the trade, not to the PC
      started = await talk(d);
      used = await drive(d, new Map([[d.A, { menu: 2, bag: [[KEY.RIGHT, 40], [KEY.A, 200], [KEY.A, 30]] }], [d.B, { ask: [true] }]]));
      const tm = [await bagCount(d.A, TM01), await bagCount(d.B, TM01)];
      t.check('(4) a TM from the TM Case: the gift completes and both end free in the world', started && used >= 0,
        `start ${started}, ${used} frames; A ${await last(d.A)}; B ${await last(d.B)}`);
      t.check('(4) TM01 moves: A 1 -> 0, B 0 -> 1', tm[0] === 0 && tm[1] === 1, `A ${tm[0]} B ${tm[1]}`);
      // (5) the Berry Pouch (DOWN, A), closed with B: the bag opens again (bound for the PC); LEFT to the Items pocket, a Potion
      started = await talk(d);
      used = await drive(d, new Map([[d.A, { menu: 2, bag: [[KEY.DOWN, 20], [KEY.A, 200], [KEY.B, 200], [KEY.LEFT, 40], [KEY.A, 30]] }],
        [d.B, { ask: [true] }]]));
      const p = [await bagCount(d.A, ITEM.POTION), await bagCount(d.B, ITEM.POTION), await bagCount(d.A, CHERI)];
      t.check('(5) the Berry Pouch closed, then a Potion: the gift completes and both end free in the world', started && used >= 0,
        `start ${started}, ${used} frames; A ${await last(d.A)}; B ${await last(d.B)}`);
      t.check('(5) one Potion moves (A 2 -> 1, B 1 -> 2), the Cheri Berry stays', p[0] === 1 && p[1] === 2 && p[2] === 1,
        `A ${p[0]} B ${p[1]}; A's Cheri Berry ${p[2]}`);
    } else t.note('(4) and (5) are FireRed\'s: Emerald\'s TMs and berries are pockets of the bag (pair-gifts (3) covers them)');
    const open = await settled(d);
    t.check('journals closed in both', open[0] === 0 && open[1] === 0, `committed + doubts: A ${open[0]} B ${open[1]}`);
  } finally { await d.close(); }
}
