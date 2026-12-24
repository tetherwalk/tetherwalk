// SPDX-License-Identifier: GPL-3.0-or-later

// difficulty-hard-in-pair-battle: at Hard, and at Custom with the route trainers on Hard, BOTH trainers of a pair battle play it
// (lib/tune.lua: the runner raises the AI flag word of each trainer's own record; lib/coop/ticks.lua names the two trainers).
// A real battle against the route pair, driven by the game's own path (Coop:_tune_knobs_tick): six turns, everybody's HP refilled.
// Checks: each of the two trainers' records holds the raised flags (its own | 7) at some turn selection; no record is raised before
// the battle. The route pair are both route trainers: Custom with two different categories is covered by the Lua tests.
// COOP_LEVEL=hard (default) or custom. Invented memory setup: each player's own strong Pokémon with only Growl, opponents too.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, giveOwn, BM } from '../lib/game.mjs';
import { sym, PLACE, REC, SPECIES } from '../lib/addr.mjs';
import { existsSync } from 'node:fs';
import { startBattle, preload, pairState, strong, turnSelect, inMain, enemyMoves, ACTION_CURSOR, MOVE_CURSOR, GROWL } from './pair-battle-switches.mjs';

export const title = 'Hard in a pair battle: both trainers play it';
export const unlocked = true;
export function skip() {
  if (!existsSync(new URL(`../../lua/data/${REC.dir ? REC.dir + '/' : ''}tune.lua`, import.meta.url))) return `${REC.id} has no difficulty table`;
  return PLACE.pairWhy;
}

const LEVEL = process.env.COOP_LEVEL === 'custom' ? 'custom' : 'hard';
const OUTCOME = sym('gBattleOutcome'), TRAINERS = sym('gTrainers'), TURNS = 6;
const bmon = (b) => A.gBattleMons + b * BM.bytes;
const record = (id) => TRAINERS + id * 40 + 0x1C; // struct Trainer: aiFlags

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [GROWL, 40]];
    await giveOwn(d.A, strong(SPECIES.TREECKO, mv)); await giveOwn(d.B, strong(SPECIES.MUDKIP, mv));
    // bench only (a build whose table is not read in the bench): read it before the rules are written
    if (process.env.COOP_PRELOAD) { await preload(d); await d.step(30); }
    const rules = LEVEL === 'custom' ? [['ai_cat_route', 'hard'], ['ai_level', 'custom']] : [['ai_level', 'hard']];
    for (const [k, v] of rules) await d.A.lua(`return tostring((coop.client:set_rule("${k}", "${v}")))`);
    const synced = (await d.until(async () => (await d.B.lua('return tostring(coop.client:_rules().ai_level)')) === LEVEL, { max: 600 })) >= 0;
    // the flag words of the whole table's head, before any battle: the two trainers' ids are only known once it starts
    const base = await d.A.rr(TRAINERS, 900 * 40);
    const started = await startBattle(d);
    t.check(`a pair battle at ${LEVEL}`, synced && started, `in B ${synced}, battle ${started}`);
    if (!started) return;
    const ids = (await d.A.lua('return coop.client.box:u16("PB_SHOW_A") .. " " .. coop.client.box:u16("PB_SHOW_B")')).split(' ').map(Number);
    const own = ids.map((id) => base.readUInt32LE(id * 40 + 0x1C));
    const seen = ids.map(() => new Set());
    let turns = 0, was = false;
    for (let n = 0; n < 1500 && turns <= TURNS; n++) {
      if ((await pairState(d.A)) !== 'battle' || (await d.A.r8(OUTCOME)) !== 0) break;
      for (let i = 0; i < 2; i++) seen[i].add(await d.A.r32(record(ids[i])));
      if (await inMain(d.A)) {
        const is = await turnSelect(d);
        if (is && !was) {
          turns++;
          await enemyMoves(d, GROWL);
          for (const b of [0, 1, 2, 3]) await d.A.w16(bmon(b) + BM.hp, await d.A.r16(bmon(b) + BM.maxHp));
        }
        was = is;
      }
      for (const e of [d.A, d.B]) {
        for (const b of [0, 2]) { await e.w8(ACTION_CURSOR + b, 0); await e.w8(MOVE_CURSOR + b, 1); }
        await e.keys(KEY.A);
      }
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
    }
    const hex = (w) => `0x${w.toString(16)}`;
    const about = (i) => `trainer ${ids[i]}: own ${hex(own[i])}, seen ${[...seen[i]].map(hex).join(' ')}`;
    for (let i = 0; i < 2; i++) {
      t.check(`trainer ${i ? 'B' : 'A'} of the pair plays ${LEVEL}: its own record holds the raised flags`,
        ids[i] > 0 && (own[i] & 7) !== 7 && seen[i].has((own[i] | 7) >>> 0), `${turns} turns; ${about(i)}`);
    }
  } finally { await d.close(); }
}
