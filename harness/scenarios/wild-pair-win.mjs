// SPDX-License-Identifier: GPL-3.0-or-later

// wild-pair-win: on winning a wild pair battle. A knocks one out with Pay Day (level 50 Treecko: 250
// money) and B the other with Tackle. (1) Pay Day split in half (setting `money`, "half"): 125 for each. (2) Each
// game's statistics: battles +1 and wild battles +1 in both games. (3) Pickup in its player's game: B's
// Zigzagoon (Pickup, no item) picks up an item in B's game, after the battle.
// Invented memory setup (it does not exist in the game): each player's Pokémon (givePokemon), 1 HP for both
// wild Pokémon, the wild Pokémon with only Growl and, for Pickup (1 in 10 at random), B's random seed set, when
// their game asks for Pickup, to one whose next 6 rolls give 0 modulo 10.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, inOverworld, givePokemon, PLAYER_PARTY, MON } from '../lib/game.mjs';
import { waitTurn, pairState, strong, enemyMoves, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { bothToRoute101, encounter, last, money, WON } from './wild-pair-battle.mjs';
import { setHp, hp, menuOf } from './wild-pair-catch-one-rule.mjs';
import { stat } from './wild-pair-catch-free.mjs';
import { chooseMoveAt } from './wild-pair-exp.mjs';
import { sym, K, SPECIES, PLACE, FAMILY } from '../lib/addr.mjs';

export const title = 'on winning: Pay Day in half, each game\'s statistics and Pickup in its player\'s game';
export const unlocked = true;

const { TREECKO, MUDKIP, ZIGZAGOON } = SPECIES, PAY_DAY = 6;
const RNG = sym('gRngValue'); // gRngValue (pret, bench only)
const PICKUP = 14; // CMD_PICKUP (patches/mailbox.h)
const STATS = { TOTAL: 7, WILD: 8 };
// Pay Day pays 5 x the level of the user x the uses: the test Pokémon are level 50, or the pair's strong level where the bench sets one
const PD = 5 * (PLACE.pair?.strong?.level ?? 50);
// A seed whose `n` consecutive Random() rolls (the game's LCG, high 16 bits) are 0 modulo 10
function seedFor(n) {
  for (let s = 1; ; s++) {
    let x = s >>> 0, ok = true;
    for (let i = 0; i < n && ok; i++) { x = (Math.imul(x, 1103515245) + 24691) >>> 0; ok = (x >>> 16) % 10 === 0; }
    if (ok) return s;
  }
}
// The same for 1.9.2's SFC32 (K.RNG_SFC32): a 16-byte state {a, b, c, ctr} for Random32 (stream 1), Random() its high 16 bits
function sfcStateFor(n) {
  for (let s = 1; ; s++) {
    let a = s >>> 0, b = Math.imul(s, 0x9E3779B9) >>> 0, c = (s ^ 0x5A5A5A5A) >>> 0, ctr = 1, ok = true;
    const st = [a, b, c, ctr];
    for (let i = 0; i < n && ok; i++) {
      const r = (a + b + ctr) >>> 0;
      ctr = (ctr + 1) >>> 0; a = (b ^ (b >>> 9)) >>> 0; b = Math.imul(c, 9) >>> 0; c = (r + ((c << 21) | (c >>> 11))) >>> 0;
      ok = (r >>> 16) % 10 === 0;
    }
    if (ok) return st;
  }
}
const seedLua = (n) => K.RNG_SFC32
  ? sfcStateFor(n).map((v, i) => `coop.client.env.mem.write32(${RNG + 4 * i}, ${v})`).join('; ')
  : `coop.client.env.mem.write32(${RNG}, ${seedFor(n)})`;
// key 0: unencrypted; the item's own bits (1.9.2 packs 10 bits, K.MON_ITEM_MASK); a game's flat 76 bytes (MON.flat): the low 10
// bits of the word at +20
const heldAt = async (e, slot) => MON.flat ? (await e.r32(PLAYER_PARTY + slot * MON.bytes + 20)) & 0x3ff
  : (await e.rr(PLAYER_PARTY + slot * 100 + 34, 2)).readUInt16LE(0) & (K.MON_ITEM_MASK ?? 0xffff);

// gMPlayInfo_BGM: the FireRed families have it indexed; Emerald's pret symbol file is not on the bench, so it is read from the game's own
// m4aSongNumStop, whose literal pool holds gMPlayTable (its first entry points at the BGM player in IWRAM), the same in every Emerald dump
async function bgmAddr(e) {
  if (FAMILY === 'frlg') return sym('gMPlayInfo_BGM');
  const f = sym('m4aSongNumStop');
  for (let a = f; a < f + 0x40; a += 4) {
    const p = await e.r32(a);
    if (p >>> 24 === 8 && (await e.r32(p)) >>> 24 === 3) return e.r32(p);
  }
  throw new Error('gMPlayInfo_BGM: no gMPlayTable in the literal pool of m4aSongNumStop');
}

export default async function (t, states) {
  if (PLACE.wildWhy) { t.note(`not on this game yet: ${PLACE.wildWhy}`); return; } // the wild pair
  const d = await Duo.start({ stateA: states.littleroot, stateB: states.littleroot });
  try {
    await d.connect();
    await givePokemon(d.A, strong(TREECKO, [[PAY_DAY, 20], [GROWL, 40]]));
    await givePokemon(d.B, strong(MUDKIP, [[TACKLE, 35], [GROWL, 40]], { slot: 0, count: 2 }));
    // the Pickup carrier: Zigzagoon, or the place's where the hack's Zigzagoon lacks it
    await givePokemon(d.B, strong(PLACE.pickupMon ?? ZIGZAGOON, [[TACKLE, 35], [GROWL, 40]], { slot: 1, count: 2 }));
    t.note('invented setup: A with a Treecko (Pay Day), B with a Mudkip and a Zigzagoon (Pickup, no item), level 50; 1 HP for the wild Pokémon; B\'s random seed set after the battle');
    await bothToRoute101(d);
    // room under the money cap (999999) for the payout where the place's bench save sits near it (PLACE.moneyRoom: a game's holds 999900)
    if (PLACE.moneyRoom) for (const e of [d.A, d.B]) await e.lua(`coop.client.save:set_money(${PLACE.moneyRoom})`);
    const m0 = [await money(d.A), await money(d.B)];
    const s0 = [await stat(d.A, STATS.TOTAL), await stat(d.A, STATS.WILD), await stat(d.B, STATS.TOTAL), await stat(d.B, STATS.WILD)];
    const legs = await encounter(d, d.A);
    const turn = await waitTurn(d, { max: 3 * 3600 });
    t.check('wild pair battle', legs >= 0 && turn && (await pairState(d.B)) === 'battle', turn ? '' : await d.diag());
    await enemyMoves(d, PLACE.harmlessMove ?? GROWL); // a move that does nothing
    // 1 HP; where the route holds Sturdy Pokemon (PLACE.grass.sturdy, a game) not 1 of 1, which is full HP and survives the hit
    for (const b of [1, 3]) await (PLACE.grass.sturdy ? d.A.w16(A.gBattleMons + b * BM.bytes + BM.hp, 1) : setHp(d.A, b, 1));
    await chooseMoveAt(d, d.A, 0, 0, 1);
    await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
    await chooseMoveAt(d, d.B, 2, 0, 3);
    // B's random seed, set right when their game asks for Pickup (CMD_PICKUP)
    const seed = seedLua(6), held0 = await heldAt(d.B, 1);
    await d.B.lua(`local b = coop.client.pair.box; local send = b.send
      b.send = function(self, c) if c.cmd == ${PICKUP} then ${seed} end return send(self, c) end`);
    // victory music: the BGM's song header (gMPlayInfo_BGM +0) must not change while one wild Pokémon still stands (the master's HP is the truth)
    const bgm = await bgmAddr(d.A), song0 = [await d.A.r32(bgm), await d.B.r32(bgm)];
    let early = null, changed = [false, false], n = 0;
    for (; n < 600; n++) {
      if (n % 1 === 0) {
        const h1 = await hp(d.A, 1), h3 = await hp(d.A, 3), one = (h1 === 0) !== (h3 === 0);
        for (const [i, e] of [d.A, d.B].entries()) if ((await e.r32(bgm)) !== song0[i]) { changed[i] = true; if (one && !early) early = `${'AB'[i]} changed the music with HP ${h1}/${h3}`; }
      }
      const owA = await inOverworld(d.A), owB = await inOverworld(d.B);
      if (owA && owB && (await pairState(d.A)) === 'nil' && (await pairState(d.B)) === 'nil') break;
      if (!owA) await d.A.keys(KEY.A);
      if (!owB) await d.B.keys(KEY.A);
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    const r = [await last(d.A), await last(d.B)], m1 = [await money(d.A), await money(d.B)];
    t.check('both win (both wild Pokémon go down)', r[0] === WON && r[1] === WON, `rounds ${n}; result A ${r[0]}, B ${r[1]}; HP ${await hp(d.A, 1)}, ${await hp(d.A, 3)}${r[0] === WON ? '' : '; ' + await d.diag()}`);
    t.check('(0) victory music: it starts when the last wild Pokémon falls, not at the first one', !early && changed[0], early ?? `music changed A ${changed[0]}, B ${changed[1]}`);
    if (PLACE.payDayWhy) t.note(`(1) Pay Day in half: not on this game yet: ${PLACE.payDayWhy} (money A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]})`);
    else t.check(`(1) Pay Day (${PD}) in half: ${PD / 2} for each`, m1[0] - m0[0] === PD / 2 && m1[1] - m0[1] === PD / 2,
      `money A ${m0[0]} -> ${m1[0]}, B ${m0[1]} -> ${m1[1]}; payout ${await last(d.A, 'payday')}, ${await last(d.B, 'payday')}`);
    const s1 = [await stat(d.A, STATS.TOTAL), await stat(d.A, STATS.WILD), await stat(d.B, STATS.TOTAL), await stat(d.B, STATS.WILD)];
    t.check('(2) statistics: battles +1 and wild battles +1 in both games', s1.every((v, i) => v - s0[i] === 1), `before ${s0}; after ${s1}`);
    let k = 0;
    if (PLACE.pickupWhy) { t.note(`(3) not on this game yet: ${PLACE.pickupWhy}`); return; }
    for (; k < 120 && (await heldAt(d.B, 1)) === 0; k++) await d.step(1);
    const held = await heldAt(d.B, 1);
    t.check('(3) Pickup in B\'s game: their Zigzagoon picks up an item after the battle', held0 === 0 && held !== 0,
      `item ${held0} -> ${held} (${k} frames); A holding ${await heldAt(d.A, 0)}`);
  } finally { await d.close(); }
}
