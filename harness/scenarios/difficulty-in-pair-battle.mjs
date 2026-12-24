// SPDX-License-Identifier: GPL-3.0-or-later

// difficulty-in-pair-battle: at Very Easy the opponents of a pair battle blunder as the table says (lib/tune.lua: the runner rewrites the
// move answer of the two opponents in the master). A pair battle is a link battle, where the game's own "command done" blanks the
// command in gBattleBufferA and waits for the word of both games, so a tuner that looks for the command never acts there.
// A real battle against the route pair, driven by the game's own path (Coop:_tune_knobs_tick): four turns, everybody's HP refilled.
// Checks: the knobs of the level are on; every decision of the two opponents goes through the tuner and is changed (Very Easy's rate is
// above 1 in doubles); the forced move is the one the game plays (its PP drops); the battle goes on in both games.
// COOP_LEVEL=easy: the same at Easy, whose rate is lower (some decisions are forced, not all).
// Invented memory setup: each player's own strong Pokémon with only Growl; two moves (Tackle, Growl) on the opponents.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, giveOwn, BM } from '../lib/game.mjs';
import { sym, PLACE, REC, SPECIES } from '../lib/addr.mjs';
import { existsSync } from 'node:fs';
import { startBattle, preload, pairState, strong, turnSelect, inMain, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';

export const title = 'Very Easy in a pair battle: the two opponents blunder as the difficulty table says';
export const unlocked = true;
export function skip() {
  if (!existsSync(new URL(`../../lua/data/${REC.dir ? REC.dir + '/' : ''}tune.lua`, import.meta.url))) return `${REC.id} has no difficulty table`;
  return PLACE.pairWhy;
}

const LEVEL = process.env.COOP_LEVEL || 'very_easy';
const OUTCOME = sym('gBattleOutcome'), TURNS = 4;
const bmon = (b) => A.gBattleMons + b * BM.bytes;
const STATS = `local k = coop.client.knobs; local t = k and k.t; if not t then return "none" end; local s = t.stats
  return string.format('{"dec":%d,"forced":%d,"land":%d,"miss":%d,"none":%d,"gone":%d,"turn":%d,"s":%s}', s.dec, s.forced, s.land, s.miss, s.none, s.gone, t.turn, tostring(k.v and k.v.s))`;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [GROWL, 40]];
    await giveOwn(d.A, strong(SPECIES.TREECKO, mv)); await giveOwn(d.B, strong(SPECIES.MUDKIP, mv));
    const ok = await d.A.lua(`return tostring((coop.client:set_rule("ai_level", "${LEVEL}")))`);
    const synced = (await d.until(async () => (await d.B.lua('return tostring(coop.client:_rules().ai_level)')) === LEVEL, { max: 600 })) >= 0;
    if (process.env.COOP_PRELOAD) { await preload(d); await d.step(2); }
    await d.A.lua('coop.client.knobs.env.probe = true return "ok"'); // counts where each forced move landed
    const started = await startBattle(d);
    t.check(`a pair battle at ${LEVEL}`, ok === 'true' && synced && started, `rule ${ok}, in B ${synced}, battle ${started}`);
    if (!started) return;
    let turns = 0, was = false, seen = 'none';
    for (let n = 0; n < 1200 && turns <= TURNS; n++) {
      if ((await pairState(d.A)) !== 'battle' || (await d.A.r8(OUTCOME)) !== 0) break;
      if (await inMain(d.A)) {
        const is = await turnSelect(d);
        if (is && !was) {
          turns++;
          for (const b of [1, 3]) for (let i = 0; i < 4; i++) {
            await d.A.w16(bmon(b) + BM.moves + 2 * i, [TACKLE, GROWL, 0, 0][i]);
            if (turns === 1) await d.A.w8(bmon(b) + BM.pp + i, i < 2 ? 30 : 0);
          }
          for (const b of [0, 1, 2, 3]) await d.A.w16(bmon(b) + BM.hp, await d.A.r16(bmon(b) + BM.maxHp));
        }
        was = is;
      }
      for (const e of [d.A, d.B]) {
        for (const b of [0, 2]) { await e.w8(ACTION_CURSOR + b, 0); await e.w8(MOVE_CURSOR + b, 1); }
        await e.keys(KEY.A);
      }
      await d.step(4); await d.A.keys(0); await d.B.keys(0); await d.step(14);
      seen = await d.A.lua(STATS);
    }
    const s = seen === 'none' ? null : JSON.parse(seen);
    t.check('the level\'s knobs run in the battle', !!s && s.s > 0, `${seen}`);
    t.check('every decision of the two opponents goes through them', !!s && s.dec >= 2 * TURNS && (LEVEL === 'very_easy' ? s.forced === s.dec : s.forced > 0), `${turns} turns; ${seen}`);
    t.check('the game plays the move they force', !!s && s.land > 0 && s.miss === 0, `${seen}`);
    t.check('the battle goes on in both games', (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle' && turns > TURNS,
      `turns ${turns}, A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
  } finally { await d.close(); }
}
