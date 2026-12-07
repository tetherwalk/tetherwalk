// SPDX-License-Identifier: GPL-3.0-or-later

// extreme-search-head-to-head: Extreme's search against another search, head to head. Bench only (the arena,
// harness/arena.mjs): nothing in play changes. Seeded mirror battles (the player's party is the trainer's own), Hard's flags on both
// seats (a search seat starts from them, difficulty-ladder-keys seatArena), every decision of both seats the search's (q = 1, as Extreme in play):
//   the enemy seat   lib/aiplus_hook.lua as in play (battler 1; doubles the team of 1 and 3), search profile EXTREME_SEARCH_HEAD_TO_HEAD_NEW or EXTREME_SEARCH_HEAD_TO_HEAD_OLD
//   the player seat  the same hook on the player side (battler 0; doubles 0 and 2: aiplus_hook's `player` side, ARENA.own), the
//                    other profile. Its fallback hands the battler back to the player controller, and the arena's own player seat
//                    (the native AI with Hard's flags) chooses, as the enemy seat's fallback goes to the native AI
// Each seed plays both orientations over the same trainers and game seeds (arm a: NEW on the enemy seat; arm b: NEW on the player
// seat), so the arena's side bias cancels in the pooled share: NEW's wins over the decided battles of both arms, with its 95 % Wilson
// interval (the gate: share > 55 %, lower bound > 50 %, over three seeds). The two hooks share one damage oracle (one request a
// frame): a request either asked is cached for the selection and serves both, so each seat's plan starts as early as alone (the
// player seat's one frame later at most).
//   COOP_ROM=<rom> COOP_LOCAL=.local-<id> EXTREME_SEARCH_HEAD_TO_HEAD_SEEDS=3601,3602,3603 [EXTREME_SEARCH_HEAD_TO_HEAD_BMODE=doubles] node harness/run.mjs extreme-search-head-to-head
// Knobs: EXTREME_SEARCH_HEAD_TO_HEAD_NEW (default base: Extreme in play), EXTREME_SEARCH_HEAD_TO_HEAD_OLD (default legacy: the search as main had it before the new search, lib/aiplus_search.lua
// M.PROFILES.legacy), EXTREME_SEARCH_HEAD_TO_HEAD_N battles per arm (default 100), EXTREME_SEARCH_HEAD_TO_HEAD_JOBS emulators at once (default 2; the shared host: at most half its
// cores), EXTREME_SEARCH_HEAD_TO_HEAD_FRESH=1 ignores the cache. Arms are cached in .local*/x1/ by ROM, mode, profiles, seed, N and a hash of the search,
// the hook, the oracle client and the arena; the summary of a run goes to .local*/x1/<rom>-<mode>-<new>-vs-<old>-summary.json.
import { readFileSync, writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { LOCAL, ROOT } from '../lib/emu.mjs';
import { REC, K, dataFile } from '../lib/addr.mjs';
import { arena, wilson, ENGINE } from '../arena.mjs';
import { addresses, CONST, luaTable, luaPath, notesOf } from './extreme-plus-hook.mjs';
import { LEVELS } from './ai-levels-per-engine.mjs';
import { limiter, MAX_PARTY } from './difficulty-ladder.mjs';

export const title = 'Extreme (bench only): one search profile against another, head to head on both seats (new Extreme against old)';
export const unlocked = true;
export function skip() {
  if (!K.ORACLE) return `no damage oracle on ${REC.id} (vanilla Emerald and FireRed rev 0 only)`;
  return undefined;
}

const pct = (x) => `${(100 * x).toFixed(1)} %`;
const MAXF = 120000; // extreme-plus-singles-strength's: a stall battle (two walls, Struggle) can run long

// The Lua: the oracle hub, both seats' hooks, the battle notes. tag e = the enemy seat, p = the player seat
export function x1Lua({ single, eprof, pprof }) {
  return `
local AD = ${luaTable(addresses())}
local C = ${luaTable(CONST)}
package.path = ${luaPath(join(ROOT, 'lua'))} .. "/?.lua;" .. package.path
package.loaded["data.symbols"] = dofile(${luaPath(dataFile('symbols.lua'))})
package.loaded["data.stub"] = dofile(${luaPath(dataFile('stub.lua'))})
local stub = package.loaded["data.stub"]
local aiplus = require("lib.aiplus")
local hook = require("lib.aiplus_hook")
local monlib = require("lib.mon")
local layout = monlib.layout(package.loaded["data.symbols"].const)
local cart = emu.memory.cart0
for i = 0, stub.size - 1 do cart:write8(stub.base + i - AD.cart, tonumber(stub.hex:sub(i * 2 + 1, i * 2 + 2), 16)) end
X1 = { single = ${single ? 'true' : 'false'}, prof = { e = ${JSON.stringify(eprof)}, p = ${JSON.stringify(pprof)} } }
ARENA.own = X1.single and { [0] = true } or { [0] = true, [2] = true }
${process.env.EXTREME_SEARCH_HEAD_TO_HEAD_DEBUG ? `
-- (EXTREME_SEARCH_HEAD_TO_HEAD_DEBUG) each singles choice the search hands to the native AI, one line: why, then each move's effect/power/calc/legal
local search = require("lib.aiplus_search")
local choose = search.choose
search.choose = function(S)
  local d, why = choose(S)
  if not d then
    local f = io.open(${JSON.stringify(process.env.EXTREME_SEARCH_HEAD_TO_HEAD_DEBUG)}, "a")
    local t = {}
    for s = 0, 3 do local c = S.us.moves[s]; if c and c.move ~= 0 then t[#t + 1] = string.format("%d:e%d/p%s/%s/%s/d%d", c.move, c.effect or -1, tostring(c.power), c.calc and "c" or "-", c.legal == false and "x" or "l", c.dmg or 0) end end
    f:write(tostring(why), " | ", table.concat(t, " "), "\\n")
    f:close()
  end
  return d, why
end
local choose_pair = search.choose_pair
search.choose_pair = function(P)
  local out = choose_pair(P)
  local f = io.open(${JSON.stringify(process.env.EXTREME_SEARCH_HEAD_TO_HEAD_DEBUG || '')}, "a")
  for b, d in pairs(out) do
    if d.kind == "native" then
      local A, t = P.ai[b], {}
      for s = 0, 3 do
        local c = A.moves[s]
        if c and c.move ~= 0 then
          local v = {}
          for tb, row in pairs(A.vs or {}) do local x = row[s]; v[#v + 1] = tb .. "=" .. (x and ((x.calc and "c" or "-") .. (x.dmg or 0)) or "nil") end
          t[#t + 1] = string.format("%d:e%d/t%d/%s/[%s]", c.move, c.effect or -1, c.target or -1, c.legal == false and "x" or "l", table.concat(v, ","))
        end
      end
      local fs = {}
      for fb in pairs(P.foes) do fs[#fs + 1] = fb end
      f:write("pair ", tostring(d.why), " b", b, " foes ", table.concat(fs, ","), " | ", table.concat(t, " "), "\\n")
    end
  end
  f:close()
  return out
end
` : ''}
-- one oracle for both seats: a request is asked once and its reply cached until the selection ends
local Hub, Front = {}, {}
Hub.__index, Front.__index = Hub, Front
local function hub_new(mem) return setmetatable({ real = aiplus.new(mem), cache = {}, fly = nil }, Hub) end
function Hub:reset() self.real:cancel(); self.cache, self.fly = {}, nil end
function Hub:pump()
  if self.real:state() == aiplus.DONE then
    local r = self.real:poll()
    if r and self.fly then self.cache[self.fly] = r end
    self.fly = nil
  end
end
function Hub:front() return setmetatable({ hub = self, jobs = {}, next_job = 1, matrix = {} }, Front) end
function Front:start(jobs) self.jobs, self.next_job, self.matrix = jobs, 1, {} end
function Front:cancel() self.jobs, self.next_job = {}, 1 end
function Front:step()
  local h = self.hub
  h:pump()
  while true do
    local j = self.jobs[self.next_job]
    if not j then return self.matrix end
    local r = h.cache[j[1] * 16 + j[2]]
    if not r then break end
    local old = self.matrix[r.attacker]
    if old then
      for t = 0, 3 do if (r.mask >> t) & 1 == 1 then old.cells[t] = r.cells[t] end end
      old.mask = old.mask | r.mask
    else
      local cells = {}
      for t = 0, 3 do cells[t] = r.cells[t] end
      self.matrix[r.attacker] = { attacker = r.attacker, mask = r.mask, cells = cells }
    end
    self.next_job = self.next_job + 1
  end
  if h.fly == nil and h.real:state() == 0 then
    local j = self.jobs[self.next_job]
    local ok, why = h.real:ask(j[1], j[2])
    if not ok then return false, why end
    h.fly = j[1] * 16 + j[2]
  end
  return nil
end

local function seat(H, player, prof)
  local o = { mem = aiplus.emu_mem(), addr = AD, engine = C.frlg == 1 and "frlg" or "emerald", mon_layout = layout,
    info_bytes = C.infoBytes, profile = prof, oracle = H:front() }
  if X1.single then
    o.battler = player and 0 or 1
    local h = hook.new(o)
    h.hooks = { [o.battler] = h }
    return h
  end
  o.player = player
  return hook.team(o)
end

local function notes(S, tag, T)
  local ans, fb, wait, plan = 0, 0, 0, 0
  for k in pairs(S.notes) do if k:sub(1, 4) == tag .. "fb_" then S.notes[k] = nil end end
  for _, h in pairs(T.hooks) do
    ans, fb = ans + h.stats.answered, fb + h.stats.fallback
    for _, w in ipairs(h.stats.waits) do if w > wait then wait = w end end
    for k, v in pairs(h.stats.whyd) do S.notes[tag .. "fb_" .. k] = (S.notes[tag .. "fb_" .. k] or 0) + v end
  end
  for _, f in ipairs(T.stats.plan_frames) do if f > plan then plan = f end end
  local most = T.stats.slice and T.stats.slice.most or 0
  S.notes[tag .. "ans"], S.notes[tag .. "fb"], S.notes[tag .. "wait"], S.notes[tag .. "plan"], S.notes[tag .. "most"] = ans, fb, wait, plan, most
end

local prev = ARENA.hook
ARENA.hook = function(S, ...)
  if prev then prev(S, ...) end
  if X1.S ~= S then
    X1.S = S
    X1.hub = hub_new(aiplus.emu_mem())
    X1.e = seat(X1.hub, false, X1.prof.e)
    X1.p = seat(X1.hub, true, X1.prof.p)
    X1.inTurn = false
  end
  local inTurn = emu:read8(AD.outcome) == 0 and (emu:read32(AD.mainFunc) & ~1) == (AD.turnSel & ~1)
  if inTurn and not X1.inTurn then X1.hub:reset() end
  X1.inTurn = inTurn
  for _, tag in ipairs({ "e", "p" }) do
    local T = X1[tag]
    local ok, err = pcall(T.frame, T)
    if not ok then S.notes[tag .. "err"] = 1; X1.err = tostring(err) end
    notes(S, tag, T)
  end
end
return "ok"`;
}

export default async function (t, states) {
  const NEW = process.env.EXTREME_SEARCH_HEAD_TO_HEAD_NEW || 'base', OLD = process.env.EXTREME_SEARCH_HEAD_TO_HEAD_OLD || 'legacy';
  const seeds = (process.env.EXTREME_SEARCH_HEAD_TO_HEAD_SEEDS ?? '3601').split(',').map(Number);
  const n = Number(process.env.EXTREME_SEARCH_HEAD_TO_HEAD_N ?? 100), jobs = Number(process.env.EXTREME_SEARCH_HEAD_TO_HEAD_JOBS ?? 2);
  const mode = process.env.EXTREME_SEARCH_HEAD_TO_HEAD_BMODE === 'doubles' ? 'doubles' : 'singles';
  const code = createHash('sha1').update([
    ...['aiplus_search.lua', 'aiplus_hook.lua', 'aiplus.lua'].map((f) => readFileSync(join(ROOT, 'lua', 'lib', f), 'utf8')),
    readFileSync(join(ROOT, 'harness', 'arena.mjs'), 'utf8'), x1Lua({ single: mode !== 'doubles', eprof: 'e', pprof: 'p' }),
  ].join('')).digest('hex').slice(0, 8);
  const dir = join(LOCAL, 'x1');
  mkdirSync(dir, { recursive: true });
  const slot = limiter(jobs);
  const t0 = Date.now();
  const play = (eprof, pprof, seed) => slot(async () => {
    const key = `${REC.id}-${mode}-${eprof}-vs-${pprof}-${code}-s${seed}-n${n}`;
    const f = join(dir, `${key}.json`);
    if (existsSync(f) && !process.env.EXTREME_SEARCH_HEAD_TO_HEAD_FRESH) return JSON.parse(readFileSync(f, 'utf8'));
    const r = await arena({ state: states.littleroot, mode, maxParty: MAX_PARTY, n, seed, maxFrames: MAXF, name: `x1-${eprof}-${pprof}-${seed}`.slice(0, 40),
      enemy: { flags: LEVELS.hard }, player: { flags: LEVELS.hard }, lua: x1Lua({ single: mode !== 'doubles', eprof, pprof }) });
    const keep = { ...r, key, at: new Date().toISOString() };
    writeFileSync(f, JSON.stringify(keep));
    return keep;
  });
  const R = await Promise.all(seeds.map((s) => Promise.all([play(NEW, OLD, s), play(OLD, NEW, s)])));
  // NEW's wins: arm a (NEW on the enemy seat) the player lost, arm b (NEW on the player seat) the player won
  const side = (rs, tag) => {
    const ns = rs.map((x) => notesOf(x.notes));
    const mx = (f) => Math.max(0, ...ns.map((x) => x[tag + f] || 0)), tot = (f) => ns.reduce((s, x) => s + (x[tag + f] || 0), 0);
    const fbs = {};
    for (const x of ns) for (const [k, v] of Object.entries(x)) if (k.startsWith(`${tag}fb_`)) fbs[k.slice(4)] = (fbs[k.slice(4)] || 0) + v;
    return { ans: tot('ans'), fb: tot('fb'), plan: mx('plan'), wait: mx('wait'), err: tot('err'), fbs };
  };
  const per = R.map(([a, b], i) => {
    const k = a.losses + b.wins, d = a.wins + a.losses + b.wins + b.losses;
    return { seed: seeds[i], a: { won: a.losses, lost: a.wins, n: a.results.length }, b: { won: b.wins, lost: b.losses, n: b.results.length }, k, d,
      share: d ? k / d : 0, ci: wilson(k, d), other: [...a.results, ...b.results].filter((x) => !['won', 'lost', 'drew'].includes(x.res)).length,
      drew: a.draws + b.draws };
  });
  const k = per.reduce((s, x) => s + x.k, 0), d = per.reduce((s, x) => s + x.d, 0);
  const ci = wilson(k, d);
  const all = R.flat().flatMap((r) => r.results);
  const newSide = side([...R.map(([a]) => a.results).flat()], 'e'), newP = side([...R.map(([, b]) => b.results).flat()], 'p');
  const oldSide = side([...R.map(([, b]) => b.results).flat()], 'e'), oldP = side([...R.map(([a]) => a.results).flat()], 'p');
  const merge = (x, y) => ({ ans: x.ans + y.ans, fb: x.fb + y.fb, plan: Math.max(x.plan, y.plan), wait: Math.max(x.wait, y.wait), err: x.err + y.err,
    fbs: Object.fromEntries([...new Set([...Object.keys(x.fbs), ...Object.keys(y.fbs)])].map((kk) => [kk, (x.fbs[kk] || 0) + (y.fbs[kk] || 0)])) });
  const S = { new: merge(newSide, newP), old: merge(oldSide, oldP), newEnemy: newSide, newPlayer: newP, oldEnemy: oldSide, oldPlayer: oldP };
  const fbText = (x) => Object.entries(x.fbs).map(([kk, v]) => `${kk} ${v}`).join(', ') || 'none';
  t.note(`${REC.id} (${ENGINE}) ${mode}: ${NEW} against ${OLD}, seeds ${seeds.join(',')} x ${n} x 2 orientations, code ${code}, ${((Date.now() - t0) / 1000).toFixed(0)} s`);
  for (const x of per) {
    t.note(`seed ${x.seed}: ${NEW} on the enemy seat won ${x.a.won} lost ${x.a.lost}; on the player seat won ${x.b.won} lost ${x.b.lost}; share ${pct(x.share)} [${pct(x.ci[0])}, ${pct(x.ci[1])}] of ${x.d} decided (drew ${x.drew}, other ${x.other})`);
  }
  t.note(`pooled: ${NEW} won ${k} of ${d} decided = ${pct(d ? k / d : 0)} [${pct(ci[0])}, ${pct(ci[1])}]`);
  for (const [name, x] of [[NEW, S.new], [OLD, S.old]]) {
    t.note(`${name}: answered ${x.ans}, fell back ${x.fb} (${fbText(x)}); plan at most ${x.plan} frames (enemy seat ${name === NEW ? S.newEnemy.plan : S.oldEnemy.plan}, player seat ${name === NEW ? S.newPlayer.plan : S.oldPlayer.plan}), an answer waited at most ${x.wait}`);
  }
  const out = { rom: REC.id, engine: ENGINE, mode, new: NEW, old: OLD, seeds, n, code, per, k, d, share: d ? k / d : 0, ci, sides: S, at: new Date().toISOString() };
  writeFileSync(join(dir, `${REC.id}-${mode}-${NEW}-vs-${OLD}-summary.json`), JSON.stringify(out, null, 1));
  if (process.env.EXTREME_SEARCH_HEAD_TO_HEAD_OUT) writeFileSync(process.env.EXTREME_SEARCH_HEAD_TO_HEAD_OUT, JSON.stringify(out));
  t.check(`${all.length} battles (${n} x 2 x ${seeds.length}), none crashed, stuck or ending otherwise`, all.length === n * 2 * seeds.length && per.every((x) => x.other === 0),
    per.map((x) => `seed ${x.seed}: ${x.other} other`).join('; '));
  t.check('neither seat\'s hook had an error', S.new.err === 0 && S.old.err === 0, `${S.new.err + S.old.err} battles with an error`);
  t.check('both seats\' searches answered (the player-side hook drives its battlers)', S.new.ans > 0 && S.old.ans > 0 && S.newPlayer.ans > 0 && S.oldPlayer.ans > 0,
    `answered: ${NEW} ${S.new.ans} (player seat ${S.newPlayer.ans}), ${OLD} ${S.old.ans} (player seat ${S.oldPlayer.ans})`);
  if (process.env.EXTREME_SEARCH_HEAD_TO_HEAD_GATE === '1') {
    t.check(`gate: ${NEW} over ${OLD} share above 55 % with the Wilson lower bound above 50 %`, d > 0 && k / d > 0.55 && ci[0] > 0.5, `${pct(d ? k / d : 0)} [${pct(ci[0])}, ${pct(ci[1])}]`);
  }
  return out;
}
