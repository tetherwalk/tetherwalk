// SPDX-License-Identifier: GPL-3.0-or-later

// rr41-ohko-clause: the one-hit KO clause's control run on Radical Red. items-dex-difficulty-settings (3) could not
// tell the clause from chance there (Radical Red's opponents hurt A at the defaults too), so this runs the same pair battle twice,
// once with the clause off and once asked for, with opponents that can only use Horn Drill and are set to level 100 against the
// pair's level 50, and the players' evasion at -6 (so a 30-accuracy move lands about 9 times in 10).
// Measured: Radical Red has no one-hit KO move. Its move table (CFRU's, tools/games/rr41.mjs layoutCheck) has no row with
// EFFECT_OHKO: Horn Drill, Guillotine and Sheer Cold are plain 1-power hits and Fissure a 100-power move; and its battle script
// commands are CFRU's own, so FireRed's Cmd_tryKO, where the clause writes its two halfwords, never runs. The clause is refused on
// rr41 (data/rr41/tweaks.lua off, data/roms.lua lacks).
// Checks: (1) the control, the clause off: Horn Drill lands on the players and never knocks one out (nothing for a clause to stop);
// (2) the clause asked for: where the game offers it, no knockout and its sites written; where the data refuse it, its code sites
// are not written and the battle is the same as (1).
// Invented memory setup (it does not exist in the game): each player's own level 50 Pokemon with Growl only (no opponent faints),
// before each turn the opponents' moves (Horn Drill in every slot) and level (100) and the players' evasion stage written in gBattleMons.
//   COOP_ROM=<FireRed English rev0> COOP_PATCH=<"Radical Red v4.1.ups"> COOP_BENCH_UNLOCK=rr41 COOP_LOCAL=.local-rr41 node harness/run.mjs rr41-ohko-clause
// Single sections: COOP_P151=1,2
import { Duo } from '../lib/duo.mjs';
import { A, BM, giveOwn } from '../lib/game.mjs';
import { REC, PLACE } from '../lib/addr.mjs';
import { startBattle, enemyMoves, chooseMove, turnSelect, strong, GROWL } from './pair-battle-switches.mjs';
import { confirmMove } from './pair-battle-levelup.mjs';

export const title = 'Radical Red: the one-hit KO clause, a control run with it off and one with it asked for (Horn Drill at level 100)';
export const unlocked = true;
export function skip() {
  if (REC.id !== 'rr41') return `Pokémon Radical Red 4.1 only (COOP_BENCH_UNLOCK=rr41); the active ROM is ${REC.id}`;
  return undefined;
}

// struct BattlePokemon (pret's FireRed layout, which CFRU keeps): level at +0x2a, statStages[STAT_EVASION] at stages + 7
const HORN_DRILL = 32, TURNS = 4, LEVEL = 0x2A, EVASION = 7;
const hpOf = (d, b) => d.A.r16(A.gBattleMons + b * BM.bytes + BM.hp);
// The clause's code sites as lib/tweaks.lua has them on this ROM: "have/original/on" each (none = the data refuse the setting)
const SITES_LUA = `local mem, out = coop.client.env.mem, {}
for _, c in ipairs(require("lib.tweaks").CODE) do
  if c[3] == "clause_ohko" then out[#out + 1] = string.format("%x/%x/%x", mem.read16(c[1]), c[2], c[4][true]) end
end
return table.concat(out, " ")`;
const offWhy = (e) => e.lua('return tostring(require("lib.tweaks").OFF.clause_ohko)');

async function rule(d, v) {
  const ok = await d.A.lua(`return tostring((coop.client:set_rule("clause_ohko", ${v})))`);
  const got = await d.until(async () => (await d.B.lua('return tostring(coop.client:_rules().clause_ohko)')) === String(v), { max: 300 });
  if (ok !== 'true' || got < 0) throw new Error(`rule clause_ohko = ${v}: set ${ok}, reaches B ${got >= 0}`);
}

// One pair battle with the clause `on`: the code sites before it, the players' HP lost, the turn of the first knockout (0 = none)
async function battle(states, on) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [GROWL, 40]];
    await giveOwn(d.A, strong(PLACE.evolve.from, mv)); await giveOwn(d.B, strong(PLACE.evolveB.from, mv));
    await rule(d, on);
    await d.step(40); // a few rounds of the client's tune (every 8 frames)
    const sites = [await d.A.lua(SITES_LUA), await d.B.lua(SITES_LUA)], why = await offWhy(d.A);
    const turn = await startBattle(d);
    const full = [await hpOf(d, 0), await hpOf(d, 2)];
    const foes = new Set();
    let ko = 0, n = 0;
    for (n = 1; n <= TURNS && turn; n++) {
      await enemyMoves(d, HORN_DRILL);
      for (const b of [1, 3]) {
        const bm = A.gBattleMons + b * BM.bytes;
        if (await hpOf(d, b)) { await d.A.w8(bm + LEVEL, 100); foes.add(await d.A.r16(bm)); }
      }
      for (const b of [0, 2]) await d.A.w8(A.gBattleMons + b * BM.bytes + BM.stages + EVASION, 0);
      await chooseMove(d, d.A, 0, 0); await confirmMove(d, d.A, 0);
      await chooseMove(d, d.B, 2, 0); await confirmMove(d, d.B, 2);
      await d.until(async () => !(await turnSelect(d)), { max: 600 });
      const fainted = async () => (await hpOf(d, 0)) === 0 || (await hpOf(d, 2)) === 0;
      await d.until(async () => (await fainted()) || (await turnSelect(d)), { max: 3600 });
      if (await fainted()) { ko = n; break; }
      await d.step(90);
    }
    const lost = full[0] - (await hpOf(d, 0)) + full[1] - (await hpOf(d, 2));
    return { sites, why, ko, lost, turns: Math.min(n, TURNS), foes: [...foes].join(','), turn };
  } finally { await d.close(); }
}
const show = (r) => `HP the players lost ${r.lost}; first knockout at turn ${r.ko || 'none'} of ${r.turns}; opponents (species) ${r.foes}; code sites A ${r.sites[0] || 'none'}, B ${r.sites[1] || 'none'}`;

export default async function (t, states) {
  const want = (n) => !process.env.COOP_P151 || process.env.COOP_P151.split(',').includes(String(n));
  t.note(`invented setup: own level 50 Pokémon with Growl only and evasion -6; the opponents with Horn Drill only, at level 100; ${TURNS} turns`);
  if (want(1)) {
    const r = await battle(states, false);
    t.check('(1) control, the clause off: Horn Drill lands on the players and knocks nobody out (the game has no one-hit KO)', r.turn && r.lost > 0 && r.ko === 0, show(r));
  }
  if (want(2)) {
    const r = await battle(states, true);
    if (r.why === 'nil') {
      t.check('(2) the clause on: its code sites written and no Horn Drill knocks anyone out', r.turn && r.ko === 0 && r.sites.every((s) => s !== ''), show(r));
    } else {
      t.check('(2) the clause asked for where the data refuse it: its code sites are not written and the battle is as in (1)',
        r.turn && r.lost > 0 && r.ko === 0 && r.sites.every((s) => s === ''), `${show(r)}; refused because: ${r.why}`);
    }
  }
}
