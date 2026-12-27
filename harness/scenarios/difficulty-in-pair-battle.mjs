// SPDX-License-Identifier: GPL-3.0-or-later

// difficulty-in-pair-battle: at Very Easy the opponents of a pair battle blunder as the table says (lib/tune.lua: the runner rewrites the
// move answer of the two opponents in the master). A pair battle is a link battle, where the game's own "command done" blanks the
// command in gBattleBufferA and waits for the word of both games, so a tuner that looks for the command never acts there.
// A real battle against the route pair, driven by the game's own path (Coop:_tune_knobs_tick): four turns, everybody's HP refilled.
// Checks: the knobs of the level are on; every decision of the two opponents goes through the tuner and is changed (Very Easy's rate is
// above 1 in doubles); the forced move is the one the game plays (its PP drops); the battle goes on in both games.
// COOP_PAIR_LEVEL picks another level (default very_easy), each checked by what it does, never by a value this file wrote:
//   hard: both shown trainers' rows of gTrainers (what the stub's ai_setup reads for each opponent) hold the three Hard flags through
//     the turns, always alike; at every frame where the table's rate is 1 (Emerald doubles), else in at least one turn. In Emerald the
//     battle engine itself is also seen deciding with them (struct AI_ThinkingStruct aiFlags); FireRed shifts them out as it decides,
//     so there what was read is only printed.
//   extreme (Extreme+ off: Extreme's own search) and extreme_plus: the search answers the moves of battlers 1 and 3, and wherever the
//     game's own AI does decide, it does so with those flags.
// Invented memory setup: each player's own strong Pokémon with only Growl; two moves (Tackle, Growl) on the opponents.
import { Duo } from '../lib/duo.mjs';
import { KEY } from '../lib/emu.mjs';
import { A, giveOwn, BM } from '../lib/game.mjs';
import { sym, PLACE, REC, SPECIES, K } from '../lib/addr.mjs';
import { existsSync } from 'node:fs';
import { startBattle, pairState, strong, turnSelect, inMain, ACTION_CURSOR, MOVE_CURSOR, GROWL, TACKLE } from './pair-battle-switches.mjs';

const LEVEL = process.env.COOP_PAIR_LEVEL ?? 'very_easy';
if (!['very_easy', 'hard', 'extreme', 'extreme_plus'].includes(LEVEL)) throw new Error(`COOP_PAIR_LEVEL=${LEVEL}: very_easy, hard, extreme or extreme_plus`);
export const title = LEVEL === 'very_easy' ? 'Very Easy in a pair battle: the two opponents blunder as the difficulty table says'
  : `${LEVEL} in a pair battle: both opponents play it`;
export const unlocked = true;
export function skip() {
  if (!existsSync(new URL(`../../lua/data/${REC.dir ? REC.dir + '/' : ''}tune.lua`, import.meta.url))) return `${REC.id} has no difficulty table`;
  return PLACE.pairWhy;
}

const OUTCOME = sym('gBattleOutcome'), TURNS = 4;
const bmon = (b) => A.gBattleMons + b * BM.bytes;
const STATS = `local k = coop.client.knobs; local t = k and k.t; if not t then return "none" end; local s = t.stats
  return string.format('{"dec":%d,"forced":%d,"land":%d,"miss":%d,"none":%d,"gone":%d,"turn":%d,"s":%s}', s.dec, s.forced, s.land, s.miss, s.none, s.gone, t.turn, tostring(k.v and k.v.s))`;

// struct BattleResources ai at +0x14, struct AI_ThinkingStruct aiFlags at +0x0C; a row of gTrainers holds its aiFlags at +28
const RES_AI = 0x14, AI_FLAGS = 0x0c, ROW_AI = 28, ROW_BYTES = K.TRAINER_SIZE ?? 0x28;
// Every frame in the master: "turn:engine:rowA:rowB", once each. The engine's word counts only when it stays the same for two frames
// (a frame can end inside the AI's own setup), else 0
const recLua = (a, b) => `
if not pdl then
  pdl = {}
  callbacks:add("frame", function()
    local r = emu:read32(${sym('gBattleResources')})
    if (r >> 24) ~= 2 then return end -- the heap (EWRAM)
    local ai = emu:read32(r + ${RES_AI})
    if (ai >> 24) ~= 2 then return end
    local f = emu:read32(ai + ${AI_FLAGS})
    local same = f == pdl.was
    pdl.was = f
    if (pdl.turn or 0) == 0 then return end
    if not same then f = 0 end
    local k = string.format("%d:%x:%x:%x", pdl.turn, f, emu:read32(pdl.a), emu:read32(pdl.b))
    if not pdl.seen[k] and #pdl.log < 200 then pdl.seen[k] = true; pdl.log[#pdl.log + 1] = k end
  end)
end
pdl.a, pdl.b = ${sym('gTrainers') + a * ROW_BYTES + ROW_AI}, ${sym('gTrainers') + b * ROW_BYTES + ROW_AI}
pdl.log, pdl.seen, pdl.turn, pdl.was = {}, {}, 0, nil
return "ok"`;
// the search's own count for battlers 1 and 3: "answered fallbacks" each (a turn with no damaging move is not a fault)
const HOOKS = `local p = coop.client.${LEVEL === 'extreme_plus' ? 'aiplus' : 'knobs_play'}; local hs = p and p.team and p.team.hooks
  local out = {}; for _, b in ipairs({ 1, 3 }) do local h = hs and hs[b]; if not h then return "none" end
    local bad = h.stats.fallback - (h.stats.whyd.search_no_damaging_move or 0); out[#out + 1] = h.stats.answered .. " " .. bad end
  return table.concat(out, " ")`;
// why each of them left a turn to the game's own AI
const WHY = `local p = coop.client.${LEVEL === 'extreme_plus' ? 'aiplus' : 'knobs_play'}; local out = {}
  for _, b in ipairs({ 1, 3 }) do local h = p and p.team and p.team.hooks and p.team.hooks[b]
    for k, n in pairs(h and h.stats.whyd or {}) do out[#out + 1] = b .. ":" .. k .. "=" .. n end end
  table.sort(out); return #out > 0 and table.concat(out, ", ") or "none"`;

export default async function (t, states) {
  const d = await Duo.start({ stateA: states.route102, stateB: states.route102 });
  try {
    await d.connect();
    const mv = [[GROWL, 40], [GROWL, 40]];
    await giveOwn(d.A, strong(SPECIES.TREECKO, mv)); await giveOwn(d.B, strong(SPECIES.MUDKIP, mv));
    if (LEVEL === 'extreme') await d.A.lua('coop.client:set_rule("ai_plus", false) return "ok"');
    const rule = LEVEL === 'extreme_plus' ? 'extreme' : LEVEL;
    const ok = await d.A.lua(`return tostring((coop.client:set_rule("ai_level", "${rule}")))`);
    const synced = (await d.until(async () => (await d.B.lua('return tostring(coop.client:_rules().ai_level)')) === rule, { max: 600 })) >= 0;
    await d.A.lua('coop.client.knobs.env.probe = true return "ok"'); // counts where each forced move landed
    const started = await startBattle(d);
    t.check(`a pair battle at ${LEVEL}`, ok === 'true' && synced && started, `rule ${ok}, in B ${synced}, battle ${started}`);
    if (!started) return;
    if (LEVEL !== 'very_easy') {
      const [a, b] = (await d.A.lua('local o = coop.client.pair.o; return o.a .. " " .. (o.lone and o.a or o.b)')).split(' ').map(Number);
      await d.A.lua(recLua(a, b));
    }
    let turns = 0, was = false, seen = 'none', first = 'none';
    for (let n = 0; n < 1200 && turns <= TURNS; n++) {
      if ((await pairState(d.A)) !== 'battle' || (await d.A.r8(OUTCOME)) !== 0) break;
      if (await inMain(d.A)) {
        const is = await turnSelect(d);
        if (is && !was) {
          turns++;
          // this scenario swaps the opponents' moves in turn 1, after they may have chosen: only what follows is judged
          if (turns === 2 && LEVEL !== 'hard' && LEVEL !== 'very_easy') first = await d.A.lua(HOOKS);
          if (LEVEL !== 'very_easy') await d.A.lua(`pdl.turn = ${turns} return "ok"`);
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
    if (LEVEL === 'very_easy') {
      const s = seen === 'none' ? null : JSON.parse(seen);
      t.check('the level\'s knobs run in the battle', !!s && s.s > 0, `${seen}`);
      t.check('every decision of the two opponents goes through them', !!s && s.dec >= 2 * TURNS && s.forced === s.dec, `${turns} turns; ${seen}`);
      t.check('the game plays the move they force', !!s && s.land > 0 && s.miss === 0, `${seen}`);
    } else {
      const rate = Number(await d.A.lua('local k = coop.client.knobs; local v = k and k.v; return tostring(v and (v.orf and 1 or v.h) or 0)'));
      const log = await d.A.lua('return table.concat(pdl.log, " ")');
      const hard = (x) => (parseInt(x, 16) & 7) === 7;
      const rec = log.split(' ').filter(Boolean).map((x) => x.split(':')).map(([, engine, a, b]) => ({ engine: hard(engine), a: hard(a), b: hard(b) }));
      t.check('both opponents\' trainers hold the Hard flags', rec.some((x) => x.a && x.b) && rec.every((x) => (rate >= 1 ? x.a && x.b : x.a === x.b)),
        `rate ${rate}; turn:engine:trainerA:trainerB ${log}`);
      if (LEVEL === 'hard' && K.BT_TWO_OPPONENTS) t.check('the engine decides with them', rec.some((x) => x.engine), `rate ${rate}; ${log}`);
      if (LEVEL !== 'hard') {
        const h = await d.A.lua(HOOKS), was1 = first.split(' ').map(Number), n = h.split(' ').map((v, i) => Number(v) - was1[i]);
        t.check('the search answers both opponents', h !== 'none' && first !== 'none' && n[0] > 0 && n[2] > 0 && n[1] === 0 && n[3] === 0, `answered and fallbacks of battlers 1, 3: ${h}, in turn 1 ${first}; why: ${await d.A.lua(WHY)}`);
      }
    }
    t.check('the battle goes on in both games', (await pairState(d.A)) === 'battle' && (await pairState(d.B)) === 'battle' && turns > TURNS,
      `turns ${turns}, A ${await pairState(d.A)}, B ${await pairState(d.B)}`);
  } finally { await d.close(); }
}
