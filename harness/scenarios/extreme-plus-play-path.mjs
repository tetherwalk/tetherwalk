// SPDX-License-Identifier: GPL-3.0-or-later

import { join } from 'node:path';
import { readFileSync, writeFileSync } from 'node:fs';
import { ROOT, LOCAL } from '../lib/emu.mjs';
import { REC, K, dataFile, ORACLE } from '../lib/addr.mjs';
import { arena } from '../arena.mjs';
import { ENGINE, EXTREME, x3DoublesLua, notesOf, tuneLua } from './extreme-plus-hook.mjs';
import { wilson } from './extreme-plus-singles-strength.mjs';
import { LEVELS } from './ai-levels-per-engine.mjs';
import { mirrorShare } from './difficulty-ladder-keys.mjs';

export const title = 'Extreme+ in play (bench only): the play path decides in a pair battle of the master, and nowhere else';
export const unlocked = true;
export function skip() {
  if (!ORACLE) return `the battle-engine symbols are not pinned for ${REC.id} (lua/data/${REC.dir}/pinned.lua)`;
  return undefined;
}

const N = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_N ?? 20);
const SEED = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_SEED ?? 316);
const CTRL = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_CTRL ?? 4);
const MAXF = 120000;
const PROFILE = process.env.COOP_EXTREME_PLUS_PLAY_PATH_PROFILE ?? '';


// the gate's extra readings, taken after every tick: the team's fallbacks (with their reasons), the longest wait of an answer, the
// frames to the plan, the replacements read back, and the host ms of the whole tick on the frames the team ran (sum, max, count) and of the
// search slices (the team's plans and the hooks' decisions and replacements, as extreme-plus-singles-strength's slice rows)
const GATE_LUA = `
  if T then
    PL.tn = PL.tn + 1
    local ans, fb, wait, rok, rbad = 0, 0, 0, 0, 0
    for k in pairs(S.notes) do if k:sub(1, 5) == "x3fb_" or k:sub(1, 5) == "x3fd_" then S.notes[k] = nil end end
    for _, h in pairs(hooks) do
      ans, fb = ans + h.stats.answered, fb + h.stats.fallback
      rok, rbad = rok + (h.stats.rep_ok or 0), rbad + (h.stats.rep_bad or 0)
      for _, w in ipairs(h.stats.waits) do if w > wait then wait = w end end
      for k, v in pairs(h.stats.why) do S.notes["x3fb_" .. k] = (S.notes["x3fb_" .. k] or 0) + v end
      -- the search's own reasons for its fallbacks ("no damaging move", "no joint pick"...), as extreme-plus-singles-strength's x3fd_ notes
      for k, v in pairs(h.stats.whyd or {}) do S.notes["x3fd_" .. k] = (S.notes["x3fd_" .. k] or 0) + v end
    end
    local plan = 0
    for _, f in ipairs(T.stats.plan_frames) do if f > plan then plan = f end end
    S.notes.x3ans, S.notes.x3fb, S.notes.x3wait, S.notes.x3plan = ans, fb, wait, plan
    if rok + rbad > 0 then S.notes.x4rep, S.notes.x4repbad = rok, rbad end
    local fmt = function(v) return string.format("%.3f", v) end
    PL.tsum, PL.tmax = PL.tsum + tms, math.max(PL.tmax, tms)
    S.notes.g_tsum, S.notes.g_tmax, S.notes.g_tn = fmt(PL.tsum), fmt(PL.tmax), PL.tn
    local st, r = T.stats.slice, { n = 0, sum = 0, max = 0, most = 0, read = 0 }
    for _, h in pairs(hooks) do
      local x = h.stats.slice
      r.n, r.sum, r.max, r.most, r.read = r.n + x.n, r.sum + x.sum, math.max(r.max, x.max), math.max(r.most, x.most), math.max(r.read, x.read)
    end
    if st.n > 0 then S.notes.f1n, S.notes.f1sum, S.notes.f1max, S.notes.f1most, S.notes.f1read = st.n, fmt(st.sum), fmt(st.max), st.most, fmt(st.read) end
    if r.n > 0 then S.notes.f1rn, S.notes.f1rsum, S.notes.f1rmax, S.notes.f1rmost, S.notes.f1rread = r.n, fmt(r.sum), fmt(r.max), r.most, fmt(r.read) end
  end
`;

// The arena hook for one case. `pair` = the table Coop.pair holds during the battle (or nil), `rules` = Pair.active_rules. The hook
// builds a bare Coop (the tick reads self.env.mem, self.env.log, self.pair, self.aiplus*) and calls its tick once a frame, the way
// Coop:on_frame does. Notes per battle: pl_on (frames the team was active), pl_ans (answers), pl_err (play errors), pl_want (the gate).
export function playLua({ pair, rules, gate = false, tbl = '', ticks = true, probe = false, solo = false }) {
  // a game with the oracle: x3DoublesLua puts the stub into the cart copy and loads the active game's data (its own ARENA.hook is replaced
  // below); a game without it only loads the game's data, as the real game does, and the gate must keep Extreme+ out
  const luaPath = (p) => JSON.stringify(p.replace(/\\/g, '/'));
  const prologue = (K.ORACLE || K.CFRU_ORACLE) ? x3DoublesLua().replace(/return "ok"$/, '') : `
package.path = ${luaPath(join(ROOT, 'lua'))} .. "/?.lua;" .. package.path
package.loaded["data.symbols"] = dofile(${luaPath(dataFile('symbols.lua'))})
package.loaded["data.stub"] = dofile(${luaPath(dataFile('stub.lua'))})
`;
  return `
${prologue}
local rules = require("lib.rules")
-- lib/coop.lua returns its module table; the class whose method is the tick is the upvalue named Coop of M.new (a bare object, no connection)
local CoopMod = require("lib.coop")
local Coop
for i = 1, 60 do
  local name, v = debug.getupvalue(CoopMod.new, i)
  if not name then break end
  if name == "Coop" then Coop = v; break end
end
assert(Coop and Coop._aiplus_tick and Coop._aiplus_solo_tick, "the Coop class has the Extreme+ ticks")
local aiplus = require("lib.aiplus")
${tuneLua()}
${PROFILE ? `require("lib.aiplus_play").PROFILE = ${JSON.stringify(PROFILE)}` : ''}
${solo ? 'require("lib.aiplus_play").SOLO = true -- the solo path is bench only' : ''}
PL = { pair = ${pair}, rules = ${rules}, ticks = ${ticks ? 'true' : 'false'} }
ARENA.hook = function(S)
  if PL.S ~= S then
    PL.S = S
    PL.coop = setmetatable({ env = { mem = aiplus.emu_mem(), log = function(s) PL.last = s end } }, Coop)
    ${tbl ? `PL.coop.knobs = require("lib.tune").runner({ mem = aiplus.emu_mem(), sym = require("data.symbols"), tbl = ${tbl}, rom_write32 = function() end${probe ? ', probe = true' : ''} })` : ''}
    PL.on, PL.tn, PL.tsum, PL.tmax = 0, 0, 0, 0
  end
  if not PL.ticks then return end
  local c = PL.coop
  c.pair = PL.pair and { state = "battle", o = PL.pair, active_rules = PL.rules, rules = PL.rules } or { state = nil, rules = PL.rules }
  local t0 = os.clock()
  local ok, err = pcall(function()
    c:_aiplus_tick()
    c:_aiplus_solo_tick()
    ${tbl ? 'c:_tune_knobs_tick()' : ''}
  end)
  local tms = (os.clock() - t0) * 1000
  if not ok then S.notes.pl_err = 1; PL.err = tostring(err); local f = io.open(os.getenv("COOP_EXTREME_PLUS_PLAY_PATH_ERR") or "/dev/null", "w"); if f then f:write(PL.err); f:close() end end
  -- the pair's team, the solo hook (S1) or the Extreme step's mix; a team has .hooks, a solo hook is its own
  local p = c.aiplus or c.aiplus_solo or (c.knobs_play and c.knobs_play:active() and c.knobs_play or nil)
  local T = p and p:active() and p.team or nil
  local hooks = T and (T.hooks or { [1] = T }) or {}
  if T then
    PL.on = PL.on + 1
    local ans = 0
    for _, h in pairs(hooks) do ans = ans + h.stats.answered end
    S.notes.pl_ans = ans
  end
  S.notes.pl_on = PL.on
  -- the shipping arm: where the production runner's forced moves landed (lib/tune.lua stats), and that it was built at all
  if PL.coop and PL.coop.knobs and PL.coop.knobs.t then
    S.notes.pl_tune = 1
    for k, v in pairs(PL.coop.knobs.t.stats) do if type(v) == "number" and v > 0 then S.notes["t" .. k] = v end end
  end
  ${gate ? GATE_LUA : ''}
  S.notes.pl_want = (c.aiplus_want or c.aiplus_solo_want) and 1 or 0
  if c.knobs_play and c.knobs_play.battles > 0 then S.notes.pl_mix = c.knobs_play.battles end
  if p and p.errors > 0 then S.notes.pl_err = p.errors end
end
return "ok"`;
}

// the table the Extreme step's mix reads in the singles cases: the singles row at COOP_EXTREME_PLUS_PLAY_PATH_Q (default 0.5), the doubles row at the shipped 1
const MIXQ = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_Q ?? 0.5);
const TBL = (q) => `{ version = 1, singles = { extreme = { q = ${q} } }, doubles = { extreme = { q = 1 } } }`;
const EXT_R = 'rules.merge({ ai_level = "extreme" })';
// Where the play path decides in a pair battle: a game with the vanilla oracle, and a CFRU game whose data says the hook and the search play its
// engine (symbols const AIPLUS_PLAY, as lib/aiplus.lua capable() reads it: Radical Red 4.1 since X-RR5). Elsewhere the gate keeps Extreme+ out.
const PLAYS = !!(K.ORACLE || (K.CFRU_ORACLE && K.AIPLUS_PLAY === 1));
const CASES = [
  { name: 'pair', mode: 'doubles', n: N, lua: { pair: '{ id = 0 }', rules: EXT_R }, decides: PLAYS },
  // a solo single trainer battle at Extreme with the switch on: Extreme+ does not decide, the battle plays Extreme
  { name: 'singles', mode: 'singles', n: N, lua: { pair: 'nil', rules: EXT_R }, decides: false },
  { name: 'singles-hard', mode: 'singles', n: CTRL, lua: { pair: 'nil', rules: 'rules.merge({ ai_level = "hard" })' }, decides: false },
  { name: 'singles-off', mode: 'singles', n: CTRL, lua: { pair: 'nil', rules: 'rules.merge({ ai_level = "extreme", ai_plus = false })' }, decides: false },
  // a solo DOUBLE battle is not a single trainer battle (gBattleTypeFlags is not BT_TRAINER): the game's own AI plays it
  { name: 'singles-double', mode: 'doubles', n: CTRL, lua: { pair: 'nil', rules: EXT_R }, decides: false },
  // the Extreme step (ai_plus off) with the search mixed in at MIXQ from the singles row: not Extreme+, but the same hook
  { name: 'singles-mix', mode: 'singles', n: N, lua: { pair: 'nil', rules: 'rules.merge({ ai_level = "extreme", ai_plus = false })', tbl: TBL(MIXQ) }, decides: false, mixes: PLAYS },
  // the same with the switch ON: the solo battle is not Extreme+'s, so the Extreme step's mix plays it as with the switch off
  { name: 'singles-plus-mix', mode: 'singles', n: N, lua: { pair: 'nil', rules: EXT_R, tbl: TBL(MIXQ) }, decides: false, mixes: PLAYS },
  { name: 'hard', mode: 'doubles', n: CTRL, lua: { pair: '{ id = 0 }', rules: 'rules.merge({ ai_level = "hard" })' }, decides: false },
  { name: 'off', mode: 'doubles', n: CTRL, lua: { pair: '{ id = 0 }', rules: 'rules.merge({ ai_level = "extreme", ai_plus = false })' }, decides: false },
  { name: 'slave', mode: 'doubles', n: CTRL, lua: { pair: '{ id = 1 }', rules: EXT_R }, decides: false },
  { name: 'wild', mode: 'doubles', n: CTRL, lua: { pair: '{ id = 0, wild = true }', rules: EXT_R }, decides: false },
];



// the gate. The singles-strength readings: the interval the play path's must overlap, and the cached native arm.
const B_F1 = { bpee: [60.7, 73.7], bpre: [63.8, 76.5] };
const pct = (x) => `${(100 * x).toFixed(1)} %`;
async function gate(t, states) {
  const GN = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_GATE_N ?? 200), GSEED = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_GATE_SEED ?? 4315);
  const t0 = Date.now();
  const base = join(LOCAL, `extreme-plus-singles-strength-${REC.id}-doubles-base-s${GSEED}-n${GN}.json`);
  let nat = null;
  try { nat = JSON.parse(readFileSync(base, 'utf8')); } catch { nat = null; }
  const run = (name, lua) => arena({ state: states.littleroot, mode: 'doubles', n: GN, seed: GSEED, maxFrames: MAXF, enemy: { flags: EXTREME },
    player: { flags: EXTREME }, lua, name: `extreme-plus-play-path-g${name}` });
  const [x3, natRun] = await Promise.all([run('play', playLua({ pair: '{ id = 0 }', rules: 'rules.merge({ ai_level = "extreme" })', gate: true })), nat ?? run('native')]);
  if (!nat) { nat = natRun; writeFileSync(base, JSON.stringify(nat)); }
  const sum = (r) => {
    const ai = r.losses, pl = r.wins, decided = ai + pl; // the arena's rates are the player seat's: the AI side is the enemy
    return { n: r.n, ai, player: pl, drew: r.draws, timeout: r.timeouts, stall: r.stalls, crash: r.crashes, decided, rate: decided ? ai / decided : 0,
      ci: wilson(ai, decided), turns: r.turns.mean };
  };
  const sx = sum(x3), sn = sum(nat);
  let gain = 0, loss = 0;
  for (let i = 0; i < Math.min(x3.results.length, nat.results.length); i++) {
    const a = x3.results[i].res === 'lost', b = nat.results[i].res === 'lost';
    if (a && !b) gain++;
    if (!a && b) loss++;
  }
  const ns = x3.results.map((x) => notesOf(x.notes));
  const tot = (k) => ns.reduce((s, x) => s + (x[k] || 0), 0);
  const max = (k) => Math.max(0, ...ns.map((x) => x[k] || 0));
  const fbs = {};
  for (const x of ns) for (const [k, v] of Object.entries(x)) if (k.startsWith('x3fb_')) fbs[k.slice(5)] = (fbs[k.slice(5)] || 0) + v;
  const line = (name, s) => `${name}: N=${s.n}, AI side won ${s.ai}, lost ${s.player}, drew ${s.drew}, timeout ${s.timeout}, stall ${s.stall}, crash ${s.crash}; AI win rate ${pct(s.rate)} [${pct(s.ci[0])}, ${pct(s.ci[1])}] over ${s.decided} decided; ${s.turns.toFixed(1)} turns mean`;
  t.note(`${REC.id} (${ENGINE}), doubles gate through the play path, seed ${GSEED}, ${((Date.now() - t0) / 1000).toFixed(0)} s${PROFILE ? `, profile ${PROFILE}` : ''}`);
  t.note(line('Extreme+ by Coop:_aiplus_tick vs native Extreme', sx));
  t.note(line('native Extreme vs native Extreme (baseline, cached)', sn));
  t.note(`difference ${((sx.rate - sn.rate) * 100).toFixed(1)} pp; paired: Extreme+ won where native lost ${gain}, the reverse ${loss}`);
  t.note(`team: answered ${tot('x3ans')}, fell back ${tot('x3fb')} (${Object.entries(fbs).map(([k, v]) => `${k} ${v}`).join(', ') || 'none'}); the joint plan took at most ${max('x3plan')} frames, an answer waited at most ${max('x3wait')} frames after its CHOOSEACTION; replacements read back ${tot('x4rep')}, ${tot('x4repbad')} bad`);
  const f1 = { n: tot('f1n'), mean: tot('f1sum') / Math.max(1, tot('f1n')), max: max('f1max'), most: max('f1most'), rn: tot('f1rn'),
    rmean: tot('f1rsum') / Math.max(1, tot('f1rn')), rmax: max('f1rmax'), rmost: max('f1rmost'), read: max('f1read'), rread: max('f1rread') };
  t.note(`slices: plan ${f1.n} slices, ${f1.mean.toFixed(3)} ms mean, ${f1.max.toFixed(3)} ms max, at most ${f1.most} for one plan, reads at most ${f1.read.toFixed(3)} ms; replacements ${f1.rn} slices, ${f1.rmean.toFixed(3)} ms mean, ${f1.rmax.toFixed(3)} ms max, at most ${f1.rmost} for one pick, reads at most ${f1.rread.toFixed(3)} ms`);
  t.note(`whole tick (Coop:_aiplus_tick) on the frames the team ran: ${tot('g_tn')} frames, ${(tot('g_tsum') / Math.max(1, tot('g_tn'))).toFixed(3)} ms mean, ${max('g_tmax').toFixed(3)} ms max`);
  writeFileSync(join(LOCAL, `extreme-plus-play-path-${REC.id}-gate-s${GSEED}-n${GN}${PROFILE ? `-${PROFILE}` : ''}.json`), JSON.stringify({ rom: REC.id, engine: ENGINE, seed: GSEED, n: GN, profile: PROFILE || 'plus', play: sx, native: sn, gain, loss, fb: fbs,
    answered: tot('x3ans'), fallbacks: tot('x3fb'), planMax: max('x3plan'), waitMax: max('x3wait'), slices: f1, tick: { n: tot('g_tn'), sum: tot('g_tsum'), max: max('g_tmax') },
    errors: tot('pl_err'), rows: x3.results.map((x) => ({ trainer: x.trainer, res: x.res, turns: x.turns, notes: x.notes })) }));
  t.check(`${GN} battles ran through the play path, none crashed`, sx.n === GN && sx.crash === 0, `${sx.n}, ${sx.crash} crashed`);
  // a failure names its battles: index, trainer, result, turns and the notes the check reads. The team ran a battle when it
  // answered or when every decision it took went back to the native AI by the search's own choice (a "search" fallback: no damaging
  // move, no joint pick): seed 4316's #168 (trainer 485, 98 turns) is such a battle, 195 search fallbacks and no answer, which the
  // first form of this check (x3ans > 0) counted as undecided
  const desc = ({ x, i }) => `#${i} trainer ${x3.results[i].trainer} ${x3.results[i].res} in ${x3.results[i].turns} turns (pl_want ${x.pl_want ?? 0}, x3ans ${x.x3ans ?? 0}, x3fb ${x.x3fb ?? 0}, pl_err ${x.pl_err ?? 0}${Object.entries(x).filter(([k]) => k.startsWith('x3fd_')).map(([k, v]) => `, ${k.slice(5)} ${v}`).join('')})`;
  const ran = (x) => x.x3ans > 0 || (x.x3fb > 0 && (x.x3fb_search || 0) === x.x3fb);
  const rows = ns.map((x, i) => ({ x, i }));
  const undecided = rows.filter(({ x }) => !(x.pl_want === 1 && ran(x) && !x.pl_err)).map(desc);
  const allNative = rows.filter(({ x }) => x.pl_want === 1 && !(x.x3ans > 0) && ran(x)).map(desc);
  if (allNative.length) t.note(`battles the team ran and left wholly to the native AI (search fallbacks only): ${allNative.slice(0, 5).join('; ')}`);
  t.check('the play path decided every battle (the gate said yes, the team ran: it answered, or the search left every decision to the native AI) and never errored', ns.length === GN && undecided.length === 0,
    `answers ${tot('x3ans')}, errors ${tot('pl_err')}${undecided.length ? `; undecided: ${undecided.slice(0, 5).join('; ')}` : ''}`);
  t.check('no timeout to the native AI: every fallback is a search fallback or none', !Object.keys(fbs).some((k) => /timeout/.test(k)), `fallbacks ${JSON.stringify(fbs)}`);
  const ref = B_F1[REC.id];
  if (ref) {
    const lo = sx.ci[0] * 100, hi = sx.ci[1] * 100;
    t.check(`win rate ${pct(sx.rate)} [${lo.toFixed(1)}, ${hi.toFixed(1)}] overlaps the singles reference [${ref[0]}, ${ref[1]}]`, lo <= ref[1] && hi >= ref[0]);
  }
  t.check(`clearly above the native baseline (${pct(sn.rate)}): the play path's lower bound is above the baseline's upper bound`, sx.ci[0] > sn.ci[1], `${pct(sx.ci[0])} vs ${pct(sn.ci[1])}`);
}

// at most `jobs` arena runs at once
async function pool(tasks, jobs) {
  const out = new Array(tasks.length);
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(jobs, tasks.length) }, async () => {
    while (next < tasks.length) { const i = next++; out[i] = await tasks[i](); }
  }));
  return out;
}
const JOBS = Math.max(1, Math.min(2, Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_JOBS ?? 2)));

// the singles gate (bench only: the plus arm turns lib/aiplus_play.lua SOLO on). Three arms over the same seeds, the player seat at Hard in all: plus (Extreme+ through the play path), ext (Extreme with
// the search mixed in at MIXQ, through the play path and an injected singles row; the shipped rows are q = 1, which is native Hard) and hard
// (native Hard flags, no hook: the mirror that carries the arena's side bias). The reading the brief asks for: Extreme+ over Hard.
async function gateSingles(t, states) {
  const GN = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_GATE_N ?? 100);
  const SEEDS = (process.env.COOP_EXTREME_PLUS_PLAY_PATH_SEEDS ?? '4701,4702,4703').split(',').map(Number);
  const arms = {
    plus: { enemy: LEVELS.extreme, lua: playLua({ pair: 'nil', rules: EXT_R, gate: true, solo: true }) },
    ext: { enemy: LEVELS.extreme, lua: playLua({ pair: 'nil', rules: 'rules.merge({ ai_level = "extreme", ai_plus = false })', gate: true, tbl: TBL(MIXQ) }) },
    hard: { enemy: LEVELS.hard, lua: undefined },
  };
  const only = (process.env.COOP_EXTREME_PLUS_PLAY_PATH_ARMS ?? 'plus,ext,hard').split(',');
  const t0 = Date.now();
  const jobs = [];
  for (const [name, a] of Object.entries(arms)) if (only.includes(name)) for (const seed of SEEDS) jobs.push({ name, seed, a });
  const runs = await pool(jobs.map((j) => () => arena({ state: states.littleroot, mode: 'singles', n: GN, seed: j.seed, maxFrames: MAXF,
    enemy: { flags: j.a.enemy }, player: { flags: LEVELS.hard }, lua: j.a.lua, name: `extreme-plus-play-path-s${j.name}${j.seed}` })), JOBS);
  const by = {};
  jobs.forEach((j, i) => { (by[j.name] ??= []).push(runs[i]); });
  const sumArm = (rs) => {
    const ai = rs.reduce((x, r) => x + r.losses, 0), pl = rs.reduce((x, r) => x + r.wins, 0), decided = ai + pl;
    return { n: rs.reduce((x, r) => x + r.n, 0), ai, player: pl, drew: rs.reduce((x, r) => x + r.draws, 0), timeout: rs.reduce((x, r) => x + r.timeouts, 0),
      stall: rs.reduce((x, r) => x + r.stalls, 0), crash: rs.reduce((x, r) => x + r.crashes, 0), decided, rate: decided ? ai / decided : 0, ci: wilson(ai, decided) };
  };
  const line = (name, s) => `${name}: N=${s.n}, AI side won ${s.ai}, lost ${s.player}, drew ${s.drew}, timeout ${s.timeout}, stall ${s.stall}, crash ${s.crash}; AI win rate ${pct(s.rate)} [${pct(s.ci[0])}, ${pct(s.ci[1])}] over ${s.decided} decided`;
  t.note(`${REC.id} (${ENGINE}), singles gate through the play path, seeds ${SEEDS.join(',')} x ${GN}, ${((Date.now() - t0) / 1000).toFixed(0)} s${PROFILE ? `, profile ${PROFILE}` : ''}`);
  const S = {};
  for (const name of Object.keys(by)) S[name] = sumArm(by[name]);
  const out = { rom: REC.id, engine: ENGINE, seeds: SEEDS, n: GN, q: MIXQ, profile: PROFILE || 'plus', arms: {} };
  for (const name of Object.keys(by)) {
    const rs = by[name], all = rs.flatMap((r) => r.results);
    const ns = all.map((x) => notesOf(x.notes));
    const tot = (k) => ns.reduce((x, n) => x + (n[k] || 0), 0);
    const max = (k) => Math.max(0, ...ns.map((n) => n[k] || 0));
    const fbs = {}, fds = {};
    for (const n of ns) for (const [k, v] of Object.entries(n)) { if (k.startsWith('x3fb_')) fbs[k.slice(5)] = (fbs[k.slice(5)] || 0) + v; if (k.startsWith('x3fd_')) fds[k.slice(5)] = (fds[k.slice(5)] || 0) + v; }
    const a = { ...S[name], answered: tot('x3ans'), fallbacks: tot('x3fb'), fb: fbs, fbWhy: fds, planMax: max('x3plan'), waitMax: max('x3wait'),
      tick: { n: tot('g_tn'), sum: tot('g_tsum'), max: max('g_tmax') }, errors: tot('pl_err'), gateYes: ns.filter((n) => n.pl_want === 1).length,
      mixed: ns.filter((n) => n.pl_mix).length, rows: all.map((x) => ({ trainer: x.trainer, res: x.res, turns: x.turns })) };
    out.arms[name] = a;
    t.note(line(name, S[name]));
    if (name !== 'hard') t.note(`  ${name}: gate said yes in ${a.gateYes} battles (${a.mixed} with the mix), answered ${a.answered}, fell back ${a.fallbacks} (${Object.entries(fbs).map(([k, v]) => `${k} ${v}`).join(', ') || 'none'}; search reasons ${Object.entries(fds).map(([k, v]) => `${k} ${v}`).join(', ') || 'none'}); plan at most ${a.planMax} frames, an answer waited at most ${a.waitMax}; whole tick on ${a.tick.n} frames: ${(a.tick.sum / Math.max(1, a.tick.n)).toFixed(3)} ms mean, ${a.tick.max.toFixed(3)} ms max; play errors ${a.errors}`);
  }
  // the Extreme arms against the Hard mirror: the arena's side bias removed with the mirror's share
  const sh = {};
  if (S.hard) for (const name of ['plus', 'ext']) if (S[name]) {
    sh[name] = mirrorShare({ k: S[name].ai, d: S[name].decided }, { k: S.hard.ai, d: S.hard.decided });
    t.note(`${name} over Hard: raw ${pct(S[name].rate)} [${pct(S[name].ci[0])}, ${pct(S[name].ci[1])}] against the player seat at Hard; mirror (Hard vs Hard) ${pct(S.hard.rate)}; side-bias-free share ${pct(sh[name].share)} [${pct(sh[name].ci[0])}, ${pct(sh[name].ci[1])}]`);
  }
  out.share = sh;
  writeFileSync(join(LOCAL, `extreme-plus-play-path-${REC.id}-singles-gate-n${GN}-q${MIXQ}${PROFILE ? `-${PROFILE}` : ''}.json`), JSON.stringify(out));
  for (const name of Object.keys(by)) t.check(`${name}: ${S[name].n} battles ran, none crashed`, S[name].n === GN * SEEDS.length && S[name].crash === 0, `${S[name].n}, ${S[name].crash} crashed`);
  if (S.plus) {
    const a = out.arms.plus;
    t.check('plus: the play path decided every battle (gate yes) and never errored', a.gateYes === a.n && a.errors === 0, `gate yes ${a.gateYes}/${a.n}, errors ${a.errors}`);
    t.check('plus: no timeout to the native AI', !Object.keys(a.fb).some((k) => /timeout/.test(k)), `fallbacks ${JSON.stringify(a.fb)}`);
    t.check(`plus: the plan fits the singles timeout (${30} frames): ${a.planMax}`, a.planMax <= 30);
    t.check(`plus over Hard: ${pct(S.plus.rate)} is at least 60 % and its Wilson lower bound ${pct(S.plus.ci[0])} is above 50 %`, S.plus.rate >= 0.6 && S.plus.ci[0] > 0.5);
  }
}

// the bit-identity proof: every level below Extreme+ in singles, and every doubles level, plays the same battles with the ticks wired in
// (Coop:_aiplus_tick, _aiplus_solo_tick and _tune_knobs_tick over a q = 1 table, the shipped one) as with no Lua at all. Compared per battle:
// trainer, result, turns. COOP_EXTREME_PLUS_PLAY_PATH_IDENT_N battles per arm (default 12), seed COOP_EXTREME_PLUS_PLAY_PATH_SEED.
async function identity(t, states) {
  const IN = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_IDENT_N ?? 12);
  const IDENT_Q = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_IDENT_Q ?? 1); // below 1 the wired singles Extreme arm must differ: the proof's own mutant
  const arms = [];
  for (const mode of ['singles', 'doubles']) for (const lv of ['original', 'hard', 'extreme_off']) arms.push({ mode, lv });
  arms.push({ mode: 'singles', lv: 'extreme_on' }); // a solo single battle with Extreme+ on plays Extreme, bit for bit
  const rulesOf = (lv) => (lv === 'extreme_off' ? 'rules.merge({ ai_level = "extreme", ai_plus = false })' : lv === 'extreme_on' ? 'rules.merge({ ai_level = "extreme" })' : `rules.merge({ ai_level = "${lv}" })`);
  const flagsOf = (lv) => LEVELS[lv === 'extreme_off' || lv === 'extreme_on' ? 'extreme' : lv];
  const tasks = [];
  for (const a of arms) for (const wired of [false, true]) tasks.push(() => arena({ state: states.littleroot, mode: a.mode, n: IN, seed: SEED, maxFrames: MAXF,
    enemy: { flags: flagsOf(a.lv) }, player: { flags: LEVELS.hard },
    lua: wired ? playLua({ pair: a.mode === 'doubles' ? '{ id = 0 }' : 'nil', rules: rulesOf(a.lv), tbl: TBL(IDENT_Q) }) : undefined, name: `extreme-plus-play-path-i${a.mode}${a.lv}${wired ? 'w' : 'n'}` }));
  const runs = await pool(tasks, JOBS);
  arms.forEach((a, i) => {
    const bare = runs[2 * i], wired = runs[2 * i + 1];
    const key = (r) => r.results.map((x) => `${x.trainer}:${x.res}:${x.turns}`);
    const kb = key(bare), kw = key(wired);
    const diff = kb.map((k, j) => (k === kw[j] ? null : `#${j} ${k} vs ${kw[j]}`)).filter(Boolean);
    const errs = wired.results.reduce((x, r) => x + (notesOf(r.notes).pl_err || 0), 0);
    t.note(`${a.mode} ${a.lv}: ${kb.length} battles bare, ${kw.length} wired, ${diff.length} differ, play errors ${errs}`);
    t.check(`${a.mode} ${a.lv}: the same ${IN} battles with the ticks wired in as with no Lua (trainer, result, turns), no play error`,
      kb.length === IN && kw.length === IN && diff.length === 0 && errs === 0 && bare.crashes === 0 && wired.crashes === 0, diff.slice(0, 3).join('; '));
  });
}

// the shipping arm: the levels below Original as the game plays them. The production tick (Coop:_tune_knobs_tick over the SHIPPED table of the
// game, lua/data/tune.lua or lua/data/<dir>/tune.lua, with the rules' level as the setting) drives the enemy of seeded trainer battles, singles and
// doubles, against a player seat at Original on the same mirror parties. Checks, per mode: the table is calibrated (tuned = true); at Original the
// runner builds no tuner and the enemy's moves are the game's own; at Very Easy and Easy it builds one, forces a move on the decisions (the rows are s >= 1: every
// decision, a random or the weakest legal move) and the forced move lands (>= 99 %); the player at Original wins more often against
// Very Easy than against Original (the direction of the calibrated step), and every battle ends without a play error. COOP_EXTREME_PLUS_PLAY_PATH_SHIP_N battles per arm
// (default 20), seed COOP_EXTREME_PLUS_PLAY_PATH_SEED. The size of each step is the calibration's, not re-read here.
async function ship(t, states) {
  const SN = Number(process.env.COOP_EXTREME_PLUS_PLAY_PATH_SHIP_N ?? 20);
  const tbl = `dofile(${JSON.stringify(dataFile('tune.lua').replace(/\\/g, '/'))})`;
  const arms = [];
  for (const mode of ['singles', 'doubles']) for (const lv of ['original', 'very_easy', 'easy']) arms.push({ mode, lv });
  const tasks = arms.map((a) => () => arena({ state: states.littleroot, mode: a.mode, n: SN, seed: SEED, maxFrames: MAXF,
    enemy: { flags: LEVELS.original }, player: { flags: LEVELS.original },
    lua: playLua({ pair: a.mode === 'doubles' ? '{ id = 0 }' : 'nil', rules: `rules.merge({ ai_level = "${a.lv}" })`, tbl, probe: true }), name: `extreme-plus-play-path-s${a.mode}${a.lv}` }));
  const runs = await pool(tasks, JOBS);
  const out = {};
  arms.forEach((a, i) => {
    const r = runs[i], ns = r.results.map((x) => notesOf(x.notes));
    const sum = (k) => ns.reduce((s, x) => s + (x[k] || 0), 0);
    const won = r.results.filter((x) => x.res === 'won').length, ended = r.results.filter((x) => x.res === 'won' || x.res === 'lost' || x.res === 'drew').length;
    out[`${a.mode}/${a.lv}`] = { won, ended, forced: sum('tforced'), land: sum('tland'), miss: sum('tmiss'), dec: sum('tdec'), built: sum('pl_tune'), errs: sum('pl_err') };
    t.note(`${a.mode} ${a.lv}: ${r.results.length} battles, the player won ${won} of ${ended}; decisions ${sum('tdec')}, forced ${sum('tforced')}, landed ${sum('tland')}, missed ${sum('tmiss')}, tuner built in ${sum('pl_tune')} battles, errors ${sum('pl_err')}`);
    t.check(`${a.mode} ${a.lv}: ${SN} battles ran and ended, none crashed, no play error`, r.results.length === SN && ended === SN && r.crashes === 0 && sum('pl_err') === 0, `${ended}/${r.results.length}, ${r.crashes} crashed`);
  });
  for (const mode of ['singles', 'doubles']) {
    const o = out[`${mode}/original`], v = out[`${mode}/very_easy`], e = out[`${mode}/easy`];
    t.check(`${mode}: at Original the runner forces nothing`, o.built === 0 && o.forced === 0);
    for (const [name, x] of [['very_easy', v], ['easy', e]]) {
      t.check(`${mode} ${name}: the shipped row builds the tuner and forces moves, and they land (>= 99 %)`, x.built > 0 && x.forced > 0 && x.land / Math.max(1, x.land + x.miss) >= 0.99, `forced ${x.forced}, landed ${x.land}, missed ${x.miss}`);
    }
    t.check(`${mode}: the player at Original wins more often against Very Easy than against Original (${v.won}/${v.ended} against ${o.won}/${o.ended})`, v.won / v.ended > o.won / o.ended);
  }
}

export default async function (t, states) {
  if (process.env.COOP_EXTREME_PLUS_PLAY_PATH_BMODE === 'ship') return ship(t, states);
  if (process.env.COOP_EXTREME_PLUS_PLAY_PATH_BMODE === 'ident') return identity(t, states);
  if (process.env.COOP_EXTREME_PLUS_PLAY_PATH_GATE === '1') return process.env.COOP_EXTREME_PLUS_PLAY_PATH_BMODE === 'singles' ? gateSingles(t, states) : gate(t, states);
  t.note(`${REC.id} (${ENGINE}), oracle ${K.ORACLE ? 'present' : K.CFRU_ORACLE ? 'CFRU' : 'absent'}, Extreme+ plays: ${PLAYS}, seed ${SEED}, pair N ${N}, control N ${CTRL}`);
  for (const c of CASES) {
    const t0 = Date.now();
    // the oracle's stub code goes into the ROM copy only where the game has it; elsewhere the arena runs on the game's own AI
    const r = await arena({ state: states.littleroot, mode: c.mode, n: c.n, seed: SEED, maxFrames: MAXF, enemy: { flags: EXTREME }, player: { flags: EXTREME },
      lua: playLua(c.lua), name: `extreme-plus-play-path-${c.name}` });
    const ns = r.results.map((x) => notesOf(x.notes));
    const sum = (k) => ns.reduce((s, x) => s + (x[k] || 0), 0);
    const ended = r.results.filter((x) => x.res === 'won' || x.res === 'lost' || x.res === 'drew').length;
    const notEnded = r.results.map((x, i) => [i, x]).filter(([, x]) => !(x.res === 'won' || x.res === 'lost' || x.res === 'drew')).map(([i, x]) => `#${i} ${x.res} after ${x.turns} turns, ${x.frames} frames`);
    if (notEnded.length) t.note(`${c.name}: not ended: ${notEnded.join('; ')}`);
    t.note(`${c.name}: ${r.results.length} battles in ${((Date.now() - t0) / 1000).toFixed(0)} s, ${ended} ended, team frames ${sum('pl_on')}, answers ${sum('pl_ans')}, gate yes in ${ns.filter((x) => x.pl_want).length}, errors ${sum('pl_err')}`);
    t.check(`${c.name}: ${c.n} battles ran, none crashed and every one ended`, r.results.length === c.n && r.crashes === 0 && ended === c.n, `${ended}/${r.results.length}, ${r.crashes} crashed`);
    if (c.mixes) {
      t.check(`${c.name}: the Extreme step's mix ran the search in some battles (q ${MIXQ}), through the singles row, with no error and no Extreme+ gate`,
        sum('pl_on') > 0 && sum('pl_ans') > 0 && sum('pl_want') === 0 && sum('pl_err') === 0, `team frames ${sum('pl_on')}, answers ${sum('pl_ans')}, mixed battles ${ns.filter((x) => x.pl_mix).length}, errors ${sum('pl_err')}`);
    } else if (c.decides) {
      t.check(`${c.name}: Extreme+ decided in every battle (the gate said yes, the team answered, no error)`,
        ns.length === c.n && ns.every((x) => x.pl_want === 1 && x.pl_ans > 0 && !x.pl_err), `answers ${sum('pl_ans')}, errors ${sum('pl_err')}`);
    } else {
      t.check(`${c.name}: Extreme+ never decided (no team, no answers, no error)`, sum('pl_on') === 0 && sum('pl_ans') === 0 && sum('pl_want') === 0 && sum('pl_err') === 0,
        `team frames ${sum('pl_on')}, answers ${sum('pl_ans')}`);
    }
  }
}
