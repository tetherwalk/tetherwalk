// SPDX-License-Identifier: GPL-3.0-or-later

import { Duo } from '../lib/duo.mjs';
import { A, MON, BM, givePokemon, benchOptions, PLAYER_PARTY } from '../lib/game.mjs';
import { startBattle, enemyMoves, fightToEnd, strong, GROWL, TACKLE } from './pair-battle-switches.mjs';
import { last } from './wild-pair-battle.mjs';
import { rule } from './wild-exp-money-settings.mjs';
import { PLACE, REC, K, dataFile } from '../lib/addr.mjs';
import { msgFmt } from '../lib/msg.mjs';
import { readFileSync, existsSync } from 'node:fs';

export const unlocked = true;
export const title = 'level cap soft, quarter and hard and EXP x2 at level 14 or 15 (the hacks give real EXP there)';
export const skip = () => (PLACE.settingsMons ? 'a game has its own EXP rules, measured by wild-exp-money-settings with its own levels' : undefined);

// NIGHT avisos (item 5): the level follows the record's own first boss level, not a number kept here (a game's list was filled from its
// leaders' parties, the hack tool tweaksLight boss); a record with no list uses the generic table's first entry, 15
// (English Emerald keeps no lua/data/<id>/tweaks.lua: the generic table's 15 applies)
const tweaksFile = dataFile('tweaks.lua');
const bossList = existsSync(tweaksFile) ? /\n\s*boss = \{ \[0\] = (\d+)/.exec(readFileSync(tweaksFile, 'utf8')) : null;
const LEVEL = bossList ? Number(bossList[1]) : 15;
// Treecko and Mudkip (medium slow): 6/5 n^3 - 15 n^2 + 100 n - 140 is 1613 at level 14, 2035 at 15 and 6458 at 21; the Pokémon starts 1 EXP over its level's start and the whole battle (about 420 EXP) must not level it up
const EXP_L = Math.round(1.2 * LEVEL ** 3) - 15 * LEVEL ** 2 + 100 * LEVEL - 140 + 1;
// A game's route pair is level 58-60 (PLACE.pair.levels), so the level 15 Pokémon need the stats the pair scenarios give their level 90 ones
const BULK = { hp: 200, stat: 300 };
const HARMLESS = PLACE.harmlessMove ?? GROWL, FINISH = PLACE.finishMove ?? TACKLE;
const TREECKO = PLACE.evolve.from, MUDKIP = PLACE.evolveB.from;
// (2)'s pair: Larvitar and Dratini (slow growth, 5/4 n^3 rounded down: 3430 at 14, 4218 at 15, 11576 at 21; ids under 252 are the same on every record)
const SLOW = { a: 246, b: 147, exp: Math.floor(1.25 * LEVEL ** 3) + 1 };
const exp = async (e) => (MON.flat ? (await e.r32(PLAYER_PARTY + 8)) >>> 11 : ((await e.rr(PLAYER_PARTY, 100)).readUInt32LE(36) & (K.MON_EXP_MASK ?? 0xFFFFFFFF)) >>> 0);

const lvl = (e) => e.r8(PLAYER_PARTY + MON.level);
async function battle(states, rules, sp = { a: TREECKO, b: MUDKIP, exp: EXP_L }) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[HARMLESS, 40], [FINISH, 35]], mon = { level: LEVEL, exp: sp.exp, ...BULK };
    await benchOptions(d);
    await givePokemon(d.A, strong(sp.a, mv, mon));
    await givePokemon(d.B, strong(sp.b, mv, mon));
    for (const [k, v] of Object.entries({ exp_pair: 100, ...rules })) await rule(d, k, v);
    await d.step(30);
    const cap = Number(await d.A.lua('return tostring(coop.client.box:u8("CAP"))'));
    const x0 = [await exp(d.A), await exp(d.B)], l0 = await lvl(d.A);
    await startBattle(d);
    await enemyMoves(d, HARMLESS);
    // the EXP of A's lead after each award (the sampler runs in every step of the fight): what each foe gave
    const awards = [];
    const step = d.step.bind(d);
    let seen = x0[0];
    d.step = async (n) => { const r = await step(n); const x = await exp(d.A); if (x !== seen) { awards.push(x - seen); seen = x; } return r; };
    let n = 0;
    n = await fightToEnd(d, { max: 3000, each: null });
    const x1 = [await exp(d.A), await exp(d.B)], l1 = await lvl(d.A);
    // how many times each game was told what the cap costs (whichever effect applies)
    const notes = ['half', 'quarter', 'hard'].map((k) => msgFmt(`note.cap_${k}`, cap));
    const told = [d.A, d.B].map((e) => e.logs.filter((l) => notes.some((n) => l.includes(n))).length);
    const right = rules.level_cap ? d.A.logs.some((l) => l.includes(msgFmt(`note.cap_${rules.level_cap_effect}`, cap))) : true;
    return { told, right, gain: [x1[0] - x0[0], x1[1] - x0[1]], res: [await last(d.A), await last(d.B)], n, cap, l0, l1, awards };
  } finally { await d.close(); }
}
const show = (r) => `result A ${r.res[0]}, B ${r.res[1]} (${r.n} presses); EXP gained A ${r.gain[0]}, B ${r.gain[1]}; cap in the box ${r.cap}; A's level ${r.l0} -> ${r.l1}; awards ${r.awards}`;
const won = (r) => r.res[0] === '1' && r.res[1] === '1';

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P230 || process.env.COOP_P230.split(',').includes(String(n));
  t.note(`invented setup: a level ${LEVEL} Treecko for A and Mudkip for B (moves ${HARMLESS} and ${FINISH}) against the route pair`);
  const base = await battle(states, {});
  // Only the FIRST award is compared: the Pokémon of (1) levels up part-way through and from then on the hack's own cap gives it 1 EXP
  // per award, so the totals of the runs are not comparable; the first foe is the same in every run (the battle is set up the same)
  const first = (r) => r.awards[0] ?? 0, b0 = first(base);
  const near = (r, div) => Math.abs(first(r) * div - b0) <= div; // the amount is floored once
  t.check('(1) defaults: they win and the first foe gives real EXP (more than 40, so halving and quartering show)', won(base) && b0 > 40, show(base));
  t.check('(1) no cap, no cap notice', base.told.every((n) => n === 0), `told ${base.told}`);
  const toldOnce = (n, r) => t.check(`(${n}) each player is told once in the session, with the right words, that the cap takes EXP`,
    r.right && r.told.every((x) => x === 1), `told ${r.told}, cap ${r.cap}`);
  if (want(2)) {
    // The first award against (1)'s (the same foe at the same level; the amount does not depend on the species); B's Pokémon gets the
    // same amount by its own percent (XP_B), so its total equals A's. Totals against (1)'s cannot be compared on rr41: (1) reaches
    // Radical Red's cap part-way through and gets 1 EXP per award from then on
    const r = await battle(states, { exp_mult: 200 }, SLOW);
    t.check(`(2) EXP x2: twice the first award of (1), and B gains what A gains`, won(r) && Math.abs(first(r) - 2 * b0) <= 2 && Math.abs(r.gain[1] - r.gain[0]) <= 3, // A CFRU game stops at the first award: B's comes later
      `defaults' first award ${b0}; slow-growth pair from ${SLOW.exp}; ${show(r)}`);
  }
  for (const [n, effect, div] of [[3, 'half', 2], [4, 'quarter', 4]]) {
    if (!want(n)) continue;
    const r = await battle(states, { level_cap: 'boss', level_cap_effect: effect });
    t.check(`(${n}) level cap boss, ${effect}: for a level ${LEVEL} at the cap: 1/${div} of the first award of (1)`,
      won(r) && r.cap <= LEVEL && first(r) > 0 && near(r, div), `defaults' first award ${b0}; ${show(r)}`);
    toldOnce(n, r);
  }
  if (want(5)) {
    const r = await battle(states, { level_cap: 'boss', level_cap_effect: 'hard' });
    t.check(`(5) level cap boss, hard: no EXP for a level ${LEVEL} at the cap`, won(r) && r.cap <= LEVEL && r.gain.every((g) => g === 0), `defaults ${base.gain}; ${show(r)}`);
    toldOnce(5, r);
  }
}
