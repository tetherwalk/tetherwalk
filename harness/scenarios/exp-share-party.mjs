// SPDX-License-Identifier: GPL-3.0-or-later

// exp-share-party: the rule exp_share "party" (the whole party) on vanilla Emerald, FireRed and LeafGreen.
// (1) alone, a mixed party (fighter, bench, fainted, Egg, level 100, bench with a Lucky Egg) against the route trainer:
//     the three that can gain share the holders' half, the rest gain nothing; then the same with "held": only the fighter.
// (2) alone, six that all gain: the amounts, the EVs of a benched one and the battle's length against "held".
// (4) alone with the EXP multiplier and the level cap.
// (5) alone and (6) as a pair: the second reaches level 100 in the middle of the split; the parts after it do not grow.
// (3) as a pair, fighter + bench each (A also an Egg, B a fainted one): each player's half, fighters' and party's parts.
// Invented memory setup (bench only): each player's own Pokemon (giveOwn), the opponents only with Growl.
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { A, giveOwn, inOverworld, partyMon, PLAYER_PARTY } from '../lib/game.mjs';
import { startBattle, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { enemies, rule, soloFight, pairFight } from './balance-exp-vs-solo.mjs';
import { PLACE, SPECIES, REC } from '../lib/addr.mjs';
import { mediumSlow } from '../../tools/route-model.mjs';

export const title = 'Exp. Share "the whole party": alone and as a pair, against "held"';
export const skip = () => (REC.engine === 'expansion' || REC.id === 'rr41' ? `${REC.id} has its own Exp. Share: the value is not offered there` : null);

const T = PLACE.trainer, MINE = PLACE.evolve.from, THEIRS = PLACE.evolveB.from, SECOND = SPECIES.TORCHIC;
const MV = [[GROWL, 40], [TACKLE, 35]], LUCKY_EGG = 197;
const FULL = 282, TOP = 1059860; // Blaziken and the medium slow total of level 100
const mon = (sp, slot, count, extra = {}) => strong(sp, MV, { slot, count, ...extra });
const x15 = (d) => Math.floor((d * 150) / 100);
// one opponent: the participants' part e and each holder's part s (n participants, h holders), as state 1 and 2 do
function parts(m, h, n = 1) {
  const calc = Math.floor((m.yield * m.level) / 7) & 0xffff, pool = Math.floor(calc / 2);
  return h ? { e: Math.max(1, Math.floor(pool / n)), s: Math.max(1, Math.floor(pool / h)), calc } : { e: Math.max(1, Math.floor(calc / n)), s: 0, calc };
}
const expOf = async (e, n) => Promise.all(Array.from({ length: n }, async (_, i) => (await partyMon(e, i)).exp));
// the EVs of party slot i (personality 0 as givePokemon writes it: the substructures in order, the EVs third)
async function evs(e, i) {
  const b = await e.rr(PLAYER_PARTY + i * 100, 100), key = (b.readUInt32LE(0) ^ b.readUInt32LE(4)) >>> 0;
  let sum = 0;
  for (const o of [56, 60]) { const w = (b.readUInt32LE(o) ^ key) >>> 0; for (let k = 0; k < (o === 56 ? 4 : 2); k++) sum += (w >>> (8 * k)) & 0xff; }
  return sum;
}

export default async function (t, states) {
  const want = (n) => !process.env.COOP_PARTY || process.env.COOP_PARTY.split(',').includes(String(n));

  // alone: `setup` gives the party, then the route trainer under `value`; the EXP each slot gained and the battle's length
  async function alone(value, setup, size, more = []) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await setup(d.A);
      // battle style "Set" (SaveBlock2 options byte 0x15, bit 1): no "switch Pokémon?" question with a bench
      const o = (await d.A.r32(A.gSaveBlock2Ptr)) + 0x15;
      await d.A.w8(o, (await d.A.r8(o)) | 2);
      await rule(d, 'exp_share', `"${value}"`);
      for (const [k, v] of more) await rule(d, k, v);
      await d.A.lua('coop.leave()'); await d.step(30);
      const x0 = await expOf(d.A, size), v0 = await evs(d.A, 1);
      for (const [dir, n] of T.sight) await d.walk(d.A, dir, n);
      for (let i = 0; i < 60 && (await inOverworld(d.A)); i++) { await d.A.press(0x001, 4, 4); await d.step(14); }
      const f = await soloFight(d, 3000);
      const x1 = await expOf(d.A, size);
      return { mons: f.mons, presses: f.n, got: x1.map((x, i) => x - x0[i]), ev: (await evs(d.A, 1)) - v0 };
    } finally { await d.close(); }
  }
  const total = (mons, f) => mons.reduce((s, m) => s + f(m), 0);

  if (want(1)) {
    const mixed = async (e) => {
      await giveOwn(e, mon(MINE, 0, 6));
      await giveOwn(e, mon(SECOND, 1, 6));
      await giveOwn(e, mon(SECOND, 2, 6, { hp: 0 }));
      await giveOwn(e, mon(SECOND, 3, 6));
      await e.w8(PLAYER_PARTY + 3 * 100 + 19, 6); // the header's hasSpecies | isEgg
      await giveOwn(e, mon(SECOND, 4, 6, { level: 100, exp: 1059860 }));
      await giveOwn(e, mon(SECOND, 5, 6, { item: LUCKY_EGG }));
    };
    const p = await alone('party', mixed, 6);
    const fighter = total(p.mons, (m) => { const q = parts(m, 3); return x15(q.e + q.s); });
    const bench = total(p.mons, (m) => x15(parts(m, 3).s)), lucky = total(p.mons, (m) => x15(x15(parts(m, 3).s)));
    const exp = [fighter, bench, 0, 0, 0, lucky];
    t.check(`(1) alone, "party": the fighter ${fighter}, the bench ${bench}, the Lucky Egg's ${lucky}; fainted, Egg and level 100 nothing`,
      p.mons.length > 0 && String(p.got) === String(exp), `got ${p.got}; expected ${exp}; ${p.presses} presses`);
    const h = await alone('held', mixed, 6);
    const solo = total(h.mons, (m) => x15(parts(m, 0).e));
    t.check(`(1) the same with "held" (nobody holds one): only the fighter, ${solo}`, String(h.got) === String([solo, 0, 0, 0, 0, 0]) && h.ev === 0,
      `got ${h.got}; benched EVs +${h.ev}`);
  }

  if (want(2)) {
    const six = async (e) => { for (let i = 0; i < 6; i++) await giveOwn(e, mon(i ? SECOND : MINE, i, 6)); };
    const p = await alone('party', six, 6), h = await alone('held', six, 6);
    const fighter = total(p.mons, (m) => { const q = parts(m, 6); return x15(q.e + q.s); }), bench = total(p.mons, (m) => x15(parts(m, 6).s));
    t.check(`(2) alone, six that gain: the fighter ${fighter}, each of the five ${bench}; a benched one gains EVs`,
      String(p.got) === String([fighter, bench, bench, bench, bench, bench]) && p.ev > 0, `got ${p.got}; EVs +${p.ev}`);
    t.note(`(2) length of the route trainer's battle: "party" ${p.presses} A presses (18 frames each), "held" ${h.presses}; ` +
      `${p.mons.length} opponents`);
  }

  if (want(3)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await giveOwn(d.A, mon(MINE, 0, 3));
      await giveOwn(d.A, mon(SECOND, 1, 3));
      await giveOwn(d.A, mon(SECOND, 2, 3));
      await d.A.w8(PLAYER_PARTY + 2 * 100 + 19, 6);
      await giveOwn(d.B, mon(THEIRS, 0, 3));
      await giveOwn(d.B, mon(SECOND, 1, 3));
      await giveOwn(d.B, mon(SECOND, 2, 3, { hp: 0 }));
      await rule(d, 'exp_pair', 100);
      await rule(d, 'exp_share', '"party"');
      await startBattle(d);
      const p = await pairFight(d);
      const ex = async (e, s) => Number(await e.lua(`local r = coop.client.last_pair; return r and tostring(r.exp[${s}] or 0) or "-1"`));
      const got = { a: [...p.a, await ex(d.A, 3)], b: [...p.b, await ex(d.B, 3)] };
      const fighter = total(p.mons, (m) => { const q = parts({ ...m }, 0); const pool = Math.floor(Math.floor(q.calc / 2) / 2); return x15(pool + Math.floor(pool / 2)); });
      const bench = total(p.mons, (m) => x15(Math.floor(Math.floor(Math.floor((Math.floor((m.yield * m.level) / 7) & 0xffff) / 2) / 2) / 2)));
      const exp = [fighter, bench, 0];
      t.check(`(3) pair, "party": each player's fighter ${fighter} and bench ${bench}; A's Egg and B's fainted nothing`,
        p.res[0] === '1' && p.res[1] === '1' && String(got.a) === String(exp) && String(got.b) === String(exp),
        `A ${got.a}, B ${got.b}; expected ${exp}; results ${p.res}`);
    } finally { await d.close(); }
  }

  // (5) and (6): slot 1 is one EXP short of level 100 (a Blaziken: nothing to evolve into), slot 2 after it on the bench.
  // The set that shares the first opponent is three; from the second opponent on it is two.
  const almost = (slot, count) => mon(FULL, slot, count, { level: 99, exp: TOP - 1 });

  if (want(5)) {
    const three = async (e) => {
      await giveOwn(e, mon(MINE, 0, 3));
      await giveOwn(e, almost(1, 3));
      await giveOwn(e, mon(SECOND, 2, 3));
    };
    const p = await alone('party', three, 3);
    const h = (i) => (i ? 2 : 3);
    const fighter = p.mons.reduce((s, m, i) => s + x15(parts(m, h(i)).e + parts(m, h(i)).s), 0);
    const bench = p.mons.reduce((s, m, i) => s + x15(parts(m, h(i)).s), 0);
    const exp = [fighter, 1, bench];
    t.check(`(5) alone, "party", the second reaches 100 during the split: the fighter ${fighter}, it 1, the third ${bench}`,
      p.mons.length > 0 && String(p.got) === String(exp), `got ${p.got}; expected ${exp}; ${p.mons.length} opponents`);
  }

  if (want(6)) {
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await giveOwn(d.A, mon(MINE, 0, 3));
      await giveOwn(d.A, almost(1, 3));
      await giveOwn(d.A, mon(SECOND, 2, 3));
      await giveOwn(d.B, mon(THEIRS, 0, 3));
      await giveOwn(d.B, mon(SECOND, 1, 3));
      await giveOwn(d.B, mon(SECOND, 2, 3));
      await rule(d, 'exp_pair', 100);
      await rule(d, 'exp_share', '"party"');
      await startBattle(d);
      const p = await pairFight(d);
      const third = Number(await d.A.lua('local r = coop.client.last_pair; return tostring(r.exp[3] or 0)'));
      // each player's half is halved again: one half to the fighter, the other among the player's receivers
      const half = (m) => Math.floor((Math.floor((m.yield * m.level) / 7) & 0xffff) / 2 / 2);
      const share = p.mons.reduce((s, m, i) => s + x15(Math.floor(half(m) / (i ? 2 : 3))), 0);
      t.check(`(6) pair, "party", A's second reaches 100 during the split: A's third ${share}`,
        p.res[0] === '1' && p.res[1] === '1' && p.a[1] === 1 && third === share, `A ${p.a}, third ${third}; B ${p.b}; results ${p.res}`);
    } finally { await d.close(); }
  }

  if (want(4)) { // the multiplier and the level cap reach the party's holders as any holder (as a pair: the client sends both)
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      for (const [e, sp] of [[d.A, MINE], [d.B, THEIRS]]) {
        const young = { level: 12, exp: mediumSlow(12), stat: 999, hp: 999 }; // under the first leader's cap
        await giveOwn(e, mon(sp, 0, 3, young));
        await giveOwn(e, mon(SECOND, 1, 3, young));
        await giveOwn(e, mon(SECOND, 2, 3, { level: 40, exp: mediumSlow(40) }));
      }
      await rule(d, 'exp_pair', 100);
      await rule(d, 'exp_mult', 200);
      await rule(d, 'level_cap', '"boss"');
      await rule(d, 'exp_share', '"party"');
      await startBattle(d);
      const p = await pairFight(d);
      const half = (m) => Math.floor((Math.floor((m.yield * m.level) / 7) & 0xffff) / 2 / 2);
      const fighter = total(p.mons, (m) => 2 * x15(half(m) + Math.floor(half(m) / 3))), bench = total(p.mons, (m) => 2 * x15(Math.floor(half(m) / 3)));
      const exp = [fighter, bench];
      t.check(`(4) pair, "party" with exp_mult 200 and the level cap: ${fighter}, ${bench}, and ${bench / 2} for the one over the cap`,
        String(p.a) === String(exp) && String(p.b) === String(exp) && Number(await d.A.lua('local r = coop.client.last_pair; return tostring(r.exp[3] or 0)')) === bench / 2,
        `A ${p.a}, B ${p.b}; A's third ${await d.A.lua('local r = coop.client.last_pair; return tostring(r.exp[3] or 0)')}`);
    } finally { await d.close(); }
  }
}
