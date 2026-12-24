// SPDX-License-Identifier: GPL-3.0-or-later

// balance-exp-vs-solo: the EXP a pair player gets, measured against solo play with the same Pokémon and levels, and
// checked to the point against the game's own formula (Cmd_getexp, pret battle_script_commands.c, reference only) as
// tools/route-model.mjs computes it. Every opponent's species and level is read from gEnemyParty when the battle starts, its
// yield from the ROM's species table. The ratio is the formula's: each opponent's calc = yield * level / 7 is split among the
// living Pokémon that faced it (gSentPokesToOpponent, all six slots of the pair's shared party), so with one participant each
// a pair player gets floor(calc / 2) where a solo player gets calc; then x1.5 for a trainer, then exp_pair.
// (1) solo (A leaves the room): the route trainer, a wild 1v1 and the big leader alone, against the formula with one participant;
// (2) as a pair at exp_pair 100, one participant each: the route pair, a wild 2v2 and the big leader alone against the two;
// (3) A with two participants (switches on turn 1): the opponents on the field split three ways, the one sent in later two ways;
// (4) Exp. Share per player: A's benched holder halves only A's share, B's fighter keeps its whole half; both players
// holding one, at the default exp_pair (the two settings compose); exp_share "none" shares nothing;
// (5) a short path: B's own level 5 Torchic through the route pair and the first gym as a pair at the default exp_pair; its
// level against the route model's level for those battles (within 1; it is exact).
// Invented memory setup (it does not exist in the game): each player's own Pokémon (giveOwn), the opponents only with Growl,
// the test warps. Single sections: COOP_P78=1,2,3,4,5
export const unlocked = true;
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, BM, giveOwn, partyMon, inOverworld, PLAYER_PARTY } from '../lib/game.mjs';
import { teleport } from '../lib/story-case.mjs';
import { look } from '../lib/bot.mjs';
import { startBattle, enemyMoves, fightToEnd, waitTurn, chooseSwitch, chooseMove, tap, strong, pairState, speciesAt, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { route101Done, encounter, last } from './wild-pair-battle.mjs';
import { menuOf } from './wild-pair-catch-one-rule.mjs';
import { PLACE, SPECIES, K, REC } from '../lib/addr.mjs';
import { gain, levelOf } from '../../tools/route-model.mjs';

export const title = 'pair EXP against solo, measured: trainer pair, lone leader, wild 2v2 and 1v1, two participants, Exp. Share, a short path';

const T = PLACE.trainer, BIG = PLACE.big, G = PLACE.gym;
const MINE = PLACE.evolve.from, THEIRS = PLACE.evolveB.from, SECOND = SPECIES.TORCHIC;
const MV = [[GROWL, 40], [TACKLE, 35]];
// pret's struct SpeciesInfo (0x1C bytes: expYield +9, growthRate +19) and struct Item (44 bytes: holdEffect +18)
const SI_BYTES = K.SPECIES_INFO_BYTES ?? 0x1c, ITEM_BYTES = K.ITEM_BYTES ?? 44, ITEM_HOLD_AT = K.ITEM_HOLD_AT ?? 18;
const yieldOf = async (e, sp) => e.r8(A.gSpeciesInfo + sp * SI_BYTES + 9);
// this ROM's Exp. Share: the item whose hold effect is HOLD_EFFECT_EXP_SHARE (gItems), not a literal id
async function expShareItem(e) {
  const b = await e.rr(A.gItems, 400 * ITEM_BYTES);
  for (let i = 1; i < 400; i++) if (b[i * ITEM_BYTES + ITEM_HOLD_AT] === K.HOLD_EFFECT_EXP_SHARE) return i;
  return 0;
}
// the opponents of the battle that has just started: { slot, species, level, yield } of every living one in gEnemyParty
export async function enemies(e) {
  const out = [];
  for (let s = 0; s < 6; s++) {
    const m = await partyMon(e, s, A.gEnemyParty);
    if (m.level > 0 && m.species > 0 && (await e.r16(A.gEnemyParty + s * 100 + 86)) > 0) out.push({ slot: s, species: m.species, level: m.level, yield: await yieldOf(e, m.species) });
  }
  return out;
}
const sum = (mons, opts) => mons.reduce((s, m) => s + gain(m.yield, m.level, typeof opts === 'function' ? opts(m) : opts), 0);
const expOf = async (e, slot = 0) => (await partyMon(e, slot)).exp;
const show = (mons) => mons.map((m) => `${m.species}:L${m.level}:y${m.yield}`).join(' ');
export async function rule(d, k, v) {
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("${k}", ${v})))`);
  const got = await d.until(async () => (await d.B.lua(`return tostring(coop.client:_rules().${k})`)) === String(v).replace(/^"|"$/g, ''), { max: 300 }); // a string rule is passed quoted (Lua)
  if (ok !== 'true' || got < 0) throw new Error(`rule ${k} = ${v}: set ${ok}, reaches B ${got >= 0}`);
  await d.step(30); // two rounds of the client's tune (every 8 frames)
}
// the pair percent the client applies (lib/coop.lua _tune): exp_mult * exp_pair * exp_pN / 10000
async function pairPct(e, n) {
  const r = (k) => e.lua(`return tostring(coop.client:_rules().${k})`).then(Number);
  return Math.floor((await r('exp_mult')) * (await r('exp_pair')) * (await r(`exp_p${n}`)) / 10000);
}

// A alone (no room): A until it is back in the free world; the opponents with Growl and A's Tackle (slot 1) every round
export async function soloFight(d, max = 1500) {
  const free = async () => (await inOverworld(d.A)) && (await d.A.r8(A.sGlobalScriptContextStatus)) === 2 && (await d.A.r8(A.sLockFieldControls)) === 0;
  await d.until(async () => !(await inOverworld(d.A)), { max: 600 });
  await d.step(240);
  const mons = await enemies(d.A);
  let n = 0;
  for (; n < max && !(await free()); n++) {
    if (!(await inOverworld(d.A))) {
      await enemyMoves(d, GROWL); await d.A.w8(ACTION_CURSOR, 0); await d.A.w8(MOVE_CURSOR, 1);
      // alone, the opponents' Growl stacks on one attacker: its attack stage held at +6 (statStages[STAT_ATK]), so a late
      // leader's full team still falls in a bounded battle (Koga's Weezing outlasted 3000 presses at -6 with his Full Restores)
      await d.A.w8(A.gBattleMons + BM.stages + 1, 12);
    }
    await d.A.keys(KEY.A); await d.step(4); await d.A.keys(0); await d.step(14);
  }
  await d.step(60);
  return { mons, n };
}
// a pair battle from its first turn: the opponents, then both until back in the world; the result of each and its EXP per slot
export async function pairFight(d, before) {
  const mons = await enemies(d.A);
  if (before) await before(mons);
  await enemyMoves(d, GROWL);
  const n = await fightToEnd(d, { max: 3000, each: () => enemyMoves(d, GROWL) });
  const ex = async (e, s) => Number(await last(e, `exp[${s}]`));
  return { mons, n, res: [await last(d.A), await last(d.B)], a: [await ex(d.A, 1), await ex(d.A, 2)], b: [await ex(d.B, 1), await ex(d.B, 2)] };
}
async function bigLeader(d, e) {
  await d.A.press(KEY.UP, 4, 4); await d.step(20);
  for (let i = 0; i < 60 && (await inOverworld(e)) && (await pairState(e)) === 'nil'; i++) { await e.press(KEY.A, 4, 4); await d.step(14); }
}
// the bench's teleport (an in-memory warp script; it works from any map): to the big leader, and to the grass spot (the
// walker on it, the other one tile behind, as wild-pair-battle's bothToRoute101)
// after a battle the defeated trainer's script still holds the field for a moment: the warp script waits until both are free
// (a level gained in the slave leaves its own message to press through, ): A in whoever is not free yet
async function settle(d) {
  for (let i = 0; i < 200; i++) {
    const fa = (await look(d.A)).free, fb = (await look(d.B)).free;
    if (fa && fb) return i;
    if (!fa) await d.A.keys(KEY.A);
    if (!fb) await d.B.keys(KEY.A);
    await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
  }
  return -1;
}
const toBig = async (d, e, at) => { await settle(d); return teleport(d, e, BIG.group, BIG.map, at[0], at[1]); };
async function toGrass(d, both = true) {
  const W = PLACE.grass;
  for (const e of [d.A, d.B]) await route101Done(e);
  await settle(d);
  if (both) await teleport(d, d.B, W.group, W.map, W.x - 1, W.y);
  await teleport(d, d.A, W.group, W.map, W.x, W.y);
  await d.step(60);
}
const won = (r) => r.res[0] === '1' && r.res[1] === '1';

// the expansion engine scales the EXP by both levels (Gen 5 formula, as wild-pair-exp and wild-exp-money-settings note): the Gen 3 split measured here
// and the route model's numbers do not apply there
export const skip = () => (REC.engine === 'expansion' ? `${REC.id} runs the expansion engine, whose EXP formula scales by both levels; balance-exp-vs-solo measures the Gen 3 Cmd_getexp` : null);

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P78 || process.env.COOP_P78.split(',').includes(String(n));
  const solo = {};

  if (want(1)) { // ---- (1) solo, one participant: A leaves the room
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await giveOwn(d.A, strong(MINE, MV));
      await d.A.lua('coop.leave()'); await d.step(30);
      t.note('invented setup: A alone (left the room) with its own level 50 Pokémon (Growl, Tackle); the opponents only with Growl');
      let x0 = await expOf(d.A);
      for (const [dir, n] of T.sight) await d.walk(d.A, dir, n);
      for (let i = 0; i < 60 && (await inOverworld(d.A)); i++) { await d.A.press(KEY.A, 4, 4); await d.step(14); }
      const tr = await soloFight(d);
      let x1 = await expOf(d.A), want1 = sum(tr.mons, { trainer: true });
      solo.trainer = { got: x1 - x0, mons: tr.mons };
      t.check(`(1) solo against the route trainer: EXP = sum of floor(yield * level / 7) * 1.5 = ${want1}`, tr.mons.length > 0 && x1 - x0 === want1,
        `gained ${x1 - x0}; opponents ${show(tr.mons)}; ${tr.n} presses`);

      x0 = x1;
      await toGrass(d, false);
      const legs = await encounter(d, d.A);
      const w = await soloFight(d);
      x1 = await expOf(d.A); want1 = sum(w.mons, {});
      solo.wild = { got: x1 - x0, mons: w.mons };
      t.check(`(1) solo against one wild Pokémon (1v1): EXP = floor(yield * level / 7) = ${want1}`, legs >= 0 && w.mons.length === 1 && x1 - x0 === want1,
        `legs ${legs}; gained ${x1 - x0}; opponent ${show(w.mons)}`);

      x0 = x1;
      await toBig(d, d.A, BIG.a);
      await bigLeader(d, d.A);
      const L = await soloFight(d, 4000);
      x1 = await expOf(d.A); want1 = sum(L.mons, { trainer: true });
      solo.big = { got: x1 - x0, mons: L.mons };
      t.check(`(1) solo against ${BIG.name}'s whole team: EXP = ${want1}`, L.mons.length >= 4 && x1 - x0 === want1, `gained ${x1 - x0}; opponents ${show(L.mons)}; ${L.n} presses`);
    } finally { await d.close(); }
  }

  if (want(2)) { // ---- (2) as a pair at exp_pair 100, one participant each
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await giveOwn(d.A, strong(MINE, MV));
      await giveOwn(d.B, strong(THEIRS, MV));
      await rule(d, 'exp_pair', 100);
      t.note('invented setup: one own level 50 Pokémon each (Growl, Tackle), exp_pair 100 (the game\'s split alone)');
      await startBattle(d);
      const p = await pairFight(d);
      const half = sum(p.mons, { n: 2, trainer: true }), full = sum(p.mons, { trainer: true });
      t.check(`(2) pair against ${PLACE.pair.names}: each player gets the sum of floor(floor(calc / 2) * 1.5) = ${half}, the solo amount for the same opponents being ${full} (ratio ${(half / full).toFixed(3)})`,
        won(p) && p.a[0] === half && p.b[0] === half, `A ${p.a[0]}, B ${p.b[0]}; opponents ${show(p.mons)}; results ${p.res}`);
      if (solo.trainer) {
        const same = solo.trainer.mons, met = same.every((s) => p.mons.some((m) => m.species === s.species && m.level === s.level));
        t.check('(1)-(2) the route trainer met in both, the same Pokémon: solo the formula for one participant, as a pair for two (half before the x1.5)',
          met && solo.trainer.got === sum(same, { trainer: true }),
          `solo ${solo.trainer.got} from ${show(same)}; as a pair the same ones give ${sum(same, { n: 2, trainer: true })} each`);
      }

      await toGrass(d);
      const legs = await encounter(d, d.A);
      const turn = await waitTurn(d, { max: 3 * 3600 });
      const w = await pairFight(d);
      const wh = sum(w.mons, { n: 2 }), wf = sum(w.mons, {});
      t.check(`(2) wild 2v2: each player gets floor(calc / 2) of each of the two = ${wh}; solo, the same two would give ${wf} in two 1v1 battles`,
        legs >= 0 && turn && w.mons.length === 2 && w.res[0] === '1' && w.a[0] === wh && w.b[0] === wh, `A ${w.a[0]}, B ${w.b[0]}; opponents ${show(w.mons)}; results ${w.res}`);

      await toBig(d, d.B, BIG.b);
      await toBig(d, d.A, BIG.a);
      await bigLeader(d, d.A);
      await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
      await waitTurn(d, { max: 3 * 3600 });
      const L = await pairFight(d);
      const lh = sum(L.mons, { n: 2, trainer: true }), lf = sum(L.mons, { trainer: true });
      t.check(`(2) ${BIG.name} alone against the two: each player gets ${lh}, solo ${lf} (ratio ${(lh / lf).toFixed(3)})${solo.big ? `, measured solo ${solo.big.got}` : ''}`,
        won(L) && L.a[0] === lh && L.b[0] === lh && (!solo.big || solo.big.got === lf), `A ${L.a[0]}, B ${L.b[0]}; opponents ${show(L.mons)}; results ${L.res}`);
    } finally { await d.close(); }
  }

  if (want(3)) { // ---- (3) two participants on A's side: A switches on turn 1
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await giveOwn(d.A, strong(MINE, MV, { slot: 0, count: 2 }));
      await giveOwn(d.A, strong(SECOND, MV, { slot: 1, count: 2 }));
      await giveOwn(d.B, strong(THEIRS, MV));
      await rule(d, 'exp_pair', 100);
      t.note('invented setup: A with two own level 50 Pokémon, B with one, exp_pair 100; turn 1: A switches its first for its second, B uses Growl');
      let sw;
      await startBattle(d);
      const p = await pairFight(d, async () => {
        await enemyMoves(d, GROWL);
        // the party menu finds a Pokémon by its species word as stored (an own one's is encrypted with the trainer id)
        sw = await chooseSwitch(d, d.A, 0, await speciesAt(d.A, 1));
        await d.until(() => menuOf(d.B, 2), { max: 3 * 3600 });
        await chooseMove(d, d.B, 2, 0);
        await waitTurn(d, { fresh: true, max: 3 * 3600 });
      });
      // on the field at the start (party slots 0 and 3): A's first, A's second (switched in) and B's; sent in later: A's second and B's
      const first = (m) => m.slot === 0 || m.slot === 3;
      const out = sum(p.mons.filter(first), { n: 3, trainer: true });
      const inn = out + sum(p.mons.filter((m) => !first(m)), { n: 2, trainer: true });
      t.check(`(3) two participants: the switched-out one gets floor(calc / 3) of the first two opponents (${out}); A's second and B's, that plus floor(calc / 2) of the later ones (${inn})`,
        sw?.found && won(p) && p.a[0] === out && p.a[1] === inn && p.b[0] === inn, `switch ${JSON.stringify(sw)}; A ${p.a}, B ${p.b}; opponents ${show(p.mons)}; results ${p.res}`);
    } finally { await d.close(); }
  }

  if (want(4)) { // ---- (4) Exp. Share per player: A's benched holder; both players' holders; exp_share "none"
    // a Duo per case: the route pair is fought once per game. kind: "a" A's holder only, "ab" both hold one, "none" A's
    // holder with exp_share "none"; pct: exp_pair (100, or the default 175 so the two settings compose)
    const shareCase = async (kind, pairPctRule) => {
      const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
      try {
        await d.connect();
        const share = await expShareItem(d.A);
        await giveOwn(d.A, strong(MINE, MV, { slot: 0, count: 2 }));
        await giveOwn(d.A, strong(SECOND, MV, { slot: 1, count: 2, item: share }));
        if (kind === 'ab') {
          await giveOwn(d.B, strong(THEIRS, MV, { slot: 0, count: 2 }));
          await giveOwn(d.B, strong(SECOND, MV, { slot: 1, count: 2, item: share }));
        } else await giveOwn(d.B, strong(THEIRS, MV));
        if (pairPctRule) await rule(d, 'exp_pair', pairPctRule);
        if (kind === 'none') await rule(d, 'exp_share', '"none"');
        const pct = await pairPct(d.A, 1), pctB = await pairPct(d.B, 2);
        t.note(`invented setup (${kind}): A with two own level 50 Pokémon, the second holding the Exp. Share (item ${share}) and never sent in; ` +
          `B with ${kind === 'ab' ? 'the same' : 'one'}; pair percent A ${pct}, B ${pctB}${kind === 'none' ? '; exp_share "none"' : ''}`);
        await startBattle(d);
        return { share, pct, pctB, p: await pairFight(d) };
      } finally { await d.close(); }
    };
    // the stub's exp_split (patches/coop.c) as the route model has it: each player's pool floor(calc / 2) (one participant each),
    // halved only for a player with a holder of its own
    let r = await shareCase('a', 100);
    let { p } = r;
    const half = sum(p.mons, { n: 2, trainer: true });
    const quarter = sum(p.mons, { n: 2, mine: 1, share: 1, trainer: true }), held = sum(p.mons, { n: 2, mine: 1, share: 1, holder: true, trainer: true });
    t.check(`(4) Exp. Share on A's bench: B's fighter keeps its whole half (${half}, as in (2)); A's holder and A's fighter share A's half (${held} and ${quarter})`,
      r.share > 0 && won(p) && p.b[0] === half && p.a[0] === quarter && p.a[1] === held,
      `A ${p.a}, B ${p.b[0]}; before the fix B's fighter got ${sum(p.mons, { n: 2, share: 1, trainer: true })}; opponents ${show(p.mons)}; results ${p.res}`);

    r = await shareCase('ab', 0);
    ({ p } = r);
    const at = (pc, o) => sum(p.mons, { ...o, n: 2, mine: 1, share: 1, trainer: true, pct: pc });
    t.check(`(4) both players hold one, at the default exp_pair (${r.pct}): each player's fighter and holder split that player's half, then the pair percent (A ${at(r.pct, {})} and ${at(r.pct, { holder: true })}, B ${at(r.pctB, {})} and ${at(r.pctB, { holder: true })})`,
      won(p) && r.pct === r.pctB && p.a[0] === at(r.pct, {}) && p.a[1] === at(r.pct, { holder: true }) && p.b[0] === at(r.pctB, {}) && p.b[1] === at(r.pctB, { holder: true }),
      `A ${p.a}, B ${p.b}; opponents ${show(p.mons)}; results ${p.res}`);

    r = await shareCase('none', 100);
    ({ p } = r);
    const h2 = sum(p.mons, { n: 2, trainer: true });
    t.check(`(4) exp_share "none" with A's holder: nothing shared, each fighter gets the plain half (${h2}), the holder 0`,
      won(p) && p.a[0] === h2 && p.b[0] === h2 && p.a[1] === 0, `A ${p.a}, B ${p.b[0]}; opponents ${show(p.mons)}; results ${p.res}`);
  }

  if (want(5)) { // ---- (5) the short path at the default exp_pair: B's level 5 starter
    const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
    try {
      await d.connect();
      await giveOwn(d.A, strong(MINE, MV));
      // Torchic (Medium Slow, as every starter): it learns nothing that asks to forget a move and does not evolve below 16
      await giveOwn(d.B, { species: SECOND, level: 5, exp: 135, hp: 200, stat: 300, moves: MV });
      const pct = await pairPct(d.B, 2), growth = await d.B.r8(A.gSpeciesInfo + SECOND * SI_BYTES + 19);
      const table = []; for (let l = 0; l <= 100; l++) table.push((await d.B.r32(A.gExperienceTables + (growth * 101 + l) * 4)) >>> 0);
      t.note(`invented setup: A with its own level 50 Pokémon, B with its own level 5 Torchic (Growl, Tackle, stats 300); the rules as they are (pair percent ${pct})`);
      let exp = 135;
      const pred = [];
      await startBattle(d);
      const r1 = await pairFight(d);
      exp += sum(r1.mons, { n: 2, trainer: true, pct }); pred.push(levelOf(table, exp));
      await settle(d);
      await teleport(d, d.B, G.group, G.map, G.b[0], G.b[1]);
      await teleport(d, d.A, G.group, G.map, G.a[0], G.a[1]);
      await d.step(60);
      await tap(d, d.A, KEY.UP, 10);
      for (let i = 0; i < 80 && (await pairState(d.A)) === 'nil'; i++) await tap(d, d.A, KEY.A, 20);
      await d.until(async () => (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle', { max: 1200 });
      await waitTurn(d, { max: 3 * 3600 });
      const r2 = await pairFight(d);
      exp += sum(r2.mons, { n: 2, trainer: true, pct }); pred.push(levelOf(table, exp));
      const m = await partyMon(d.B, 0), lvl = (await d.B.rr(PLAYER_PARTY + 84, 1))[0];
      t.check(`(5) B's Torchic after ${PLACE.pair.names} and ${G.names} as a pair: level ${lvl} (EXP ${m.exp}); the route model's formula gives level ${pred[1]} (EXP ${exp}), within 1`,
        won(r1) && won(r2) && Math.abs(lvl - pred[1]) <= 1 && m.exp === exp, `after the first ${pred[0]}; gains ${r1.b[0]} + ${r2.b[0]}; opponents ${show(r1.mons)} | ${show(r2.mons)}`);
    } finally { await d.close(); }
  }
}
