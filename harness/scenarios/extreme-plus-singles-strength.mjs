// SPDX-License-Identifier: GPL-3.0-or-later

// extreme-plus-singles-strength: a first strength reading of Extreme+ in singles. Seeded mirror
// battles (the player's party is the trainer's own) on the active ROM, two arms over the same trainers and seeds:
//   x2      the AI battler is Extreme+ (lua/lib/aiplus_hook.lua), the player seat is the game's own AI with native Extreme flags
//   native  the AI battler is the game's own AI with native Extreme flags, the same player seat (the baseline)
// The reading is the AI side's win rate in each arm with its 95 % Wilson interval, and the paired difference. The >= 15 pp gate
// is the play-path gate's: here a miss is a result, so the only checks are that the battles ran (N per arm, no crash, no softlock) and that
// the hook never had an error. COOP_EXTREME_PLUS_SINGLES_STRENGTH_N (default 100) battles per arm, COOP_EXTREME_PLUS_SINGLES_STRENGTH_SEED (default 315). The rows go to
// .local*/extreme-plus-singles-strength-<rom>.json. The battle loop is extreme-plus-hook's (harness/scenarios/extreme-plus-hook.mjs).
// COOP_EXTREME_PLUS_SINGLES_STRENGTH_MODE=doubles reads doubles instead, in x0's arena doubles mode (harness/arena.mjs): its seeded double
// trainers, the mirror party, both seats with native Extreme flags; the x3 arm drives the two AI battlers with aiplus_hook's team
// (extreme-plus-hook's x3DoublesLua), the native arm leaves them to the game. Rows to .local*/extreme-plus-singles-strength-<rom>-doubles.json, with the frame budget.
// the search runs over frames, one slice a frame: both modes report the host time of
// each slice (mean, max), the most slices a decision took, and the frames the plan took; doubles also the whole hook's frame.
import { readFileSync, writeFileSync, existsSync, mkdirSync } from 'node:fs';
import { join } from 'node:path';
import { createHash } from 'node:crypto';
import { LOCAL, ROOT } from '../lib/emu.mjs';
import { REC, K } from '../lib/addr.mjs';
import { startEmu, battle, trainers, rng, EXTREME, ENGINE, x3DoublesLua, notesOf, T4_PROFILE } from './extreme-plus-hook.mjs';
import { arena } from '../arena.mjs';
import { LEVELS } from './ai-levels-per-engine.mjs';
import { limiter, MAX_PARTY } from './difficulty-ladder.mjs';
import { mirrorShare } from './difficulty-ladder-keys.mjs';

export const title = 'Extreme+ (bench only): first strength reading, seeded singles mirror battles against native Extreme';
export const unlocked = true;
export function skip() {
  if (!K.ORACLE) return `no damage oracle on ${REC.id} (vanilla Emerald and FireRed rev 0 only)`;
  return undefined;
}

export function wilson(k, n, z = 1.96) {
  if (!n) return [0, 1];
  const p = k / n, d = 1 + z * z / n, c = p + z * z / (2 * n), m = z * Math.sqrt(p * (1 - p) / n + z * z / (4 * n * n));
  return [Math.max(0, (c - m) / d), Math.min(1, (c + m) / d)];
}

const N = Number(process.env.COOP_EXTREME_PLUS_SINGLES_STRENGTH_N ?? 100);
const SEED = Number(process.env.COOP_EXTREME_PLUS_SINGLES_STRENGTH_SEED ?? 315);
// COOP_EXTREME_PLUS_SINGLES_STRENGTH_ARMS=x2 runs the Extreme+ arm alone and takes the baseline from the last full reading of the same seed and N
// (native against native is deterministic per seed: the tuning loop needs only the arm that changed)
const ARMS = (process.env.COOP_EXTREME_PLUS_SINGLES_STRENGTH_ARMS ?? 'x2,native').split(',');
// a stall battle (two walls, Struggle) can run past 60000 frames; a battle still out at MAXF frames is a timeout, and a softlock
// only if no turn began in its last STUCK frames
const MAXF = 120000, STUCK = 6000;
const pct = (x) => `${(100 * x).toFixed(1)} %`;

async function arm(name, mode, games, state) {
  let e = await startEmu(`extreme-plus-singles-strength-${name}`);
  const rows = [];
  try {
    for (const g of games) {
      // no timeout passed: the hook's own applies (30 singles, 40 doubles)
      const b = await battle(e, { state, trainer: g.trainer, seed: g.seed, mode, player: 'native', flags: EXTREME, maxFrames: MAXF });
      rows.push({ ...g, ...b, ...(mode === 'x2' && b.res !== 'crash' ? await f1Singles(e) : {}) });
      // a host that died costs one battle, not the rest of the arm: the next battle gets a new emulator
      if (b.res === 'crash') { await e.close().catch(() => {}); e = await startEmu(`extreme-plus-singles-strength-${name}`); }
    }
  } finally {
    await e.close();
  }
  return rows;
}

function summary(rows) {
  const ai = rows.filter((x) => x.res === 'lost').length; // the player lost: the AI side won
  const pl = rows.filter((x) => x.res === 'won').length;
  const decided = ai + pl;
  const ci = wilson(ai, decided);
  return { n: rows.length, ai, player: pl, drew: rows.filter((x) => x.res === 'drew').length, timeout: rows.filter((x) => x.res === 'timeout').length,
    crash: rows.filter((x) => x.res === 'crash').length, decided, rate: decided ? ai / decided : 0, ci,
    turns: rows.reduce((s, x) => s + (x.turns || 0), 0) / Math.max(1, rows.length) };
}

const MODE = process.env.COOP_EXTREME_PLUS_SINGLES_STRENGTH_MODE ?? 'singles';

// a slice's cost, in battle notes: f1n slices, f1sum and f1max their host ms, f1most the most slices one decision took;
// f1r* the same for the replacements; f1hook the longest frame of the whole team hook (reads, oracle, slice), f1hookn its frames
const F1_DOUBLES = `
local inner = ARENA.hook
ARENA.hook = function(S)
  local t0 = os.clock()
  inner(S)
  local ms = (os.clock() - t0) * 1000
  local T = X3D.team
  if not T then return end
  local f1 = X3D.f1
  if not f1 or f1.S ~= S then f1 = { S = S, hook = 0, hookn = 0 }; X3D.f1 = f1 end
  if ms > f1.hook then f1.hook = ms end
  f1.hookn = f1.hookn + 1
  local st, r = T.stats.slice, { n = 0, sum = 0, max = 0, most = 0, read = 0 }
  for _, h in pairs(T.hooks) do
    local x = h.stats.slice
    r.n, r.sum, r.max, r.most, r.read = r.n + x.n, r.sum + x.sum, math.max(r.max, x.max), math.max(r.most, x.most), math.max(r.read, x.read)
  end
  local fmt = function(v) return string.format("%.3f", v) end
  if st.n > 0 then S.notes.f1n, S.notes.f1sum, S.notes.f1max, S.notes.f1most, S.notes.f1read = st.n, fmt(st.sum), fmt(st.max), st.most, fmt(st.read) end
  if r.n > 0 then S.notes.f1rn, S.notes.f1rsum, S.notes.f1rmax, S.notes.f1rmost, S.notes.f1rread = r.n, fmt(r.sum), fmt(r.max), r.most, fmt(r.read) end
  S.notes.f1hook = fmt(f1.hook)
  if T.plans and T.plans.err then S.notes.f1err = (T.plans.err:gsub("[%s,=]", "_")) end
end
`;
const F1_SINGLES = `return (function()
  local H = X2.H
  if not H then return "0 0 0 0 0 0" end
  local st, pf = H.stats.slice, 0
  for _, f in ipairs(H.stats.plan_frames) do if f > pf then pf = f end end
  return string.format("%d %.3f %.3f %d %d %.3f", st.n, st.sum, st.max, st.most, pf, st.read)
end)()`;
async function f1Singles(e) {
  const [n, sum, max, most, plan, read] = String(await e.lua(F1_SINGLES)).split(' ').map(Number);
  return { f1n: n, f1sum: sum, f1max: max, f1most: most, f1plan: plan, f1read: read };
}

async function doubles(t, states) {
  const t0 = Date.now();
  const run = (name, lua) => arena({ state: states.littleroot, mode: 'doubles', n: N, seed: SEED, maxFrames: MAXF, enemy: { flags: EXTREME },
    player: { flags: EXTREME }, lua, name: `extreme-plus-singles-strength-d${name}` });
  // the baseline is deterministic per seed and N: it is kept per seed set and reused by COOP_EXTREME_PLUS_SINGLES_STRENGTH_ARMS=x2
  const base = join(LOCAL, `extreme-plus-singles-strength-${REC.id}-doubles-base-s${SEED}-n${N}.json`);
  let natPrev = null;
  if (!ARMS.includes('native')) {
    try { natPrev = JSON.parse(readFileSync(base, 'utf8')); } catch { natPrev = null; }
    if (!natPrev) throw new Error(`COOP_EXTREME_PLUS_SINGLES_STRENGTH_ARMS=x2 needs a full doubles reading of seed ${SEED}, N ${N} (${base})`);
  }
  if (!ARMS.includes('x2')) {
    // COOP_EXTREME_PLUS_SINGLES_STRENGTH_ARMS=native: the baseline alone (it does not depend on the decision layer: it can run while that is tuned)
    const nat = await run('native');
    writeFileSync(base, JSON.stringify(nat));
    t.note(`${REC.id} (${ENGINE}), doubles baseline only, seed ${SEED}, N ${N}: ${((Date.now() - t0) / 1000).toFixed(0)} s`);
    t.check(`${N} baseline battles ran, none crashed`, nat.results.length === N && nat.crashes === 0, `${nat.results.length}`);
    return;
  }
  const [x3, nat] = await Promise.all([run('x3', x3DoublesLua({ q: process.env.COOP_T1_Q === undefined ? undefined : Number(process.env.COOP_T1_Q), profile: T4_PROFILE || undefined }).replace(/return "ok"$/, `${F1_DOUBLES}return "ok"`)), natPrev ?? run('native')]);
  if (!natPrev) writeFileSync(base, JSON.stringify(nat));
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
  t.note(`${REC.id} (${ENGINE}), doubles, seed ${SEED}, ${((Date.now() - t0) / 1000).toFixed(0)} s${natPrev ? ', baseline from the last full reading' : ''}${process.env.COOP_X4_TUNE ? `, tune ${process.env.COOP_X4_TUNE}` : ''}`);
  t.note(line('Extreme+ team vs native Extreme', sx));
  t.note(line('native Extreme vs native Extreme (baseline)', sn));
  t.note(`difference ${((sx.rate - sn.rate) * 100).toFixed(1)} pp; paired: Extreme+ won where native lost ${gain}, the reverse ${loss}`);
  t.note(`team: answered ${tot('x3ans')}, fell back ${tot('x3fb')} (${Object.entries(fbs).map(([k, v]) => `${k} ${v}`).join(', ') || 'none'}); frame budget: the joint plan took at most ${max('x3plan')} frames, an answer waited at most ${max('x3wait')} frames after its CHOOSEACTION${tot('x4plans') ? `; the plan took ${(tot('x4mssum') / tot('x4plans')).toFixed(2)} ms mean, ${max('x4msmax').toFixed(2)} ms max (host time, ${tot('x4plans')} plans)` : ''}`);
  const f1 = { n: tot('f1n'), mean: tot('f1sum') / Math.max(1, tot('f1n')), max: max('f1max'), most: max('f1most'), rn: tot('f1rn'),
    rmean: tot('f1rsum') / Math.max(1, tot('f1rn')), rmax: max('f1rmax'), rmost: max('f1rmost'), read: max('f1read'), rread: max('f1rread'), hook: max('f1hook') };
  if (f1.n) t.note(`slices: plan ${f1.n} slices, ${f1.mean.toFixed(3)} ms mean, ${f1.max.toFixed(3)} ms max, at most ${f1.most} for one plan (its reads' frame included), the reads at most ${f1.read.toFixed(3)} ms; replacements ${f1.rn} slices, ${f1.rmean.toFixed(3)} ms mean, ${f1.rmax.toFixed(3)} ms max, at most ${f1.rmost} for one pick, the reads at most ${f1.rread.toFixed(3)} ms; the whole team hook's longest frame ${f1.hook.toFixed(3)} ms`);
  writeFileSync(join(LOCAL, `extreme-plus-singles-strength-${REC.id}-doubles-s${SEED}-n${N}${natPrev ? '-x' : ''}${T4_PROFILE ? `-${T4_PROFILE}` : ''}.json`), JSON.stringify({ rom: REC.id, engine: ENGINE, mode: 'doubles', seed: SEED, n: N, x3: sx, native: sn, gain, loss,
    answered: tot('x3ans'), fallback: tot('x3fb'), fbs, rep: tot('x4rep'), repBad: tot('x4repbad'), tune: process.env.COOP_X4_TUNE ?? '', planMax: max('x3plan'), planMsMax: max('x4msmax'), planMs: tot('x4mssum') / Math.max(1, tot('x4plans')), waitMax: max('x3wait'), f1, rows: { x3: x3.results, native: nat.results } }, null, 1));
  t.check(`${N} battles per arm ran, none crashed`, sx.n === N && sn.n === N && sx.crash === 0 && sn.crash === 0, `${sx.n}/${sn.n}`);
  // the arena's "timeout" is a battle out of time that stopped taking turns (a softlock); its "stall" still took turns
  t.check('no softlock: every battle out of time was still taking turns', sx.timeout === 0 && sn.timeout === 0, `${sx.timeout} Extreme+ and ${sn.timeout} baseline softlocks, ${sx.stall}/${sn.stall} stalls`);
  t.check('the team never had an error and answered moves', tot('x3err') === 0 && tot('x3ans') > 0, `${tot('x3err')} battles with an error, ${tot('x3ans')} answers`);
  // the team's replacements (search.DOUBLES_REPLACE): each one answered is the mon that came in
  t.check('every team replacement is the mon that came in', tot('x4repbad') === 0, `${tot('x4rep')} read back, ${tot('x4repbad')} bad`);
}

function t4Arms() {
  const tuneQ = (mode) => {
    const f = join(ROOT, 'private', 'docs', 'tune', `${REC.id}.json`);
    const q = JSON.parse(readFileSync(f, 'utf8')).rows?.[mode]?.extreme?.q;
    if (typeof q !== 'number') throw new Error(`COOP_T4_ARMS: no extreme q for ${mode} in ${f}`);
    return q;
  };
  const mode = process.env.COOP_T4_BMODE === 'doubles' ? 'doubles' : 'singles';
  return (process.env.COOP_T4_ARMS ?? 'base:base,plus:plus').split(',').map((s) => {
    const [name, profile = 'base', qs = '1', level = 'extreme'] = s.split(':');
    const q = qs === 'tune' ? tuneQ(mode) : Number(qs);
    if (!LEVELS[level] || !(q > 0 && q <= 1)) throw new Error(`COOP_T4_ARMS: bad arm ${s}`);
    return { name, profile, q, level, qs };
  });
}
async function t4(t, states) {
  const mode = process.env.COOP_T4_BMODE === 'doubles' ? 'doubles' : 'singles';
  const player = process.env.COOP_T4_PLAYER ?? 'hard';
  const seeds = (process.env.COOP_T4_SEEDS ?? '4401').split(',').map(Number);
  const n = Number(process.env.COOP_T4_N ?? 100), jobs = Number(process.env.COOP_T4_JOBS ?? 3);
  const arms = t4Arms();
  const code = createHash('sha1').update(['aiplus_search.lua', 'aiplus_hook.lua'].map((f) => readFileSync(join(ROOT, 'lua', 'lib', f), 'utf8')).join('')).digest('hex').slice(0, 8);
  const dir = join(LOCAL, 't4');
  mkdirSync(dir, { recursive: true });
  const slot = limiter(jobs);
  const t0 = Date.now();
  const key = (a) => `${REC.id}-${mode}-${a.profile}${a.profile === 'base' ? '' : `-${code}`}-q${a.q}-${a.level}-vs-${player}`;
  const play = (a, seed) => slot(async () => {
    const f = join(dir, `${key(a)}-s${seed}-n${n}.json`);
    if (existsSync(f) && !process.env.COOP_T4_FRESH) return JSON.parse(readFileSync(f, 'utf8'));
    const lua = x3DoublesLua({ q: a.q < 1 ? a.q : undefined, profile: a.profile, single: mode !== 'doubles', why: true, diag: process.env.COOP_T4_DIAG === '1' });
    const r = await arena({ state: states.littleroot, mode, maxParty: MAX_PARTY, n, seed, maxFrames: MAXF, name: `t4-${a.name}-${seed}`.slice(0, 40),
      enemy: { flags: LEVELS[a.level] }, player: { flags: LEVELS[player] }, lua });
    const keep = { ...r, key: key(a), at: new Date().toISOString() };
    writeFileSync(f, JSON.stringify(keep));
    return keep;
  });
  const R = await Promise.all(arms.map((a) => Promise.all(seeds.map((s) => play(a, s)))));
  const rows = R.map((rs) => rs.flatMap((r) => r.results));
  const pre = (ns, p) => { const o = {}; for (const x of ns) for (const [kk, v] of Object.entries(x)) if (kk.startsWith(p)) o[kk.slice(p.length)] = (o[kk.slice(p.length)] || 0) + v; return o; };
  const top = (o) => Object.entries(o).sort((x, y) => y[1] - x[1]).slice(0, 12).map(([k, v]) => `${k} ${v}`).join(', ') || 'none';
  const sumOf = (rs) => {
    const k = rs.filter((x) => x.res === 'lost').length, w = rs.filter((x) => x.res === 'won').length;
    const ns = rs.map((x) => notesOf(x.notes));
    const mx = (f) => Math.max(0, ...ns.map((x) => x[f] || 0)), tot = (f) => ns.reduce((s, x) => s + (x[f] || 0), 0);
    const fbs = {};
    for (const x of ns) for (const [kk, v] of Object.entries(x)) if (kk.startsWith('x3fb_')) fbs[kk.slice(5)] = (fbs[kk.slice(5)] || 0) + v;
    return { n: rs.length, k, d: k + w, rate: k + w ? k / (k + w) : 0, ci: wilson(k, k + w), drew: rs.filter((x) => x.res === 'drew').length,
      other: rs.filter((x) => !['won', 'lost', 'drew'].includes(x.res)).length, plan: mx('x3plan'), wait: mx('x3wait'), ans: tot('x3ans'),
      fb: tot('x3fb'), err: tot('x3err'), fbs, fds: pre(ns, 'x3fd_'), ue: pre(ns, 'x3ue_'), turns: rs.reduce((s, x) => s + (x.turns || 0), 0) / Math.max(1, rs.length) };
  };
  const S = rows.map(sumOf);
  const timeout = mode === 'doubles' ? 40 : 30; // lib/aiplus_hook.lua TIMEOUT_DOUBLES / TIMEOUT
  t.note(`${REC.id} (${ENGINE}) ${mode}, player seat ${player}, seeds ${seeds.join(',')} x ${n}, code ${code}, ${((Date.now() - t0) / 1000).toFixed(0)} s`);
  arms.forEach((a, i) => t.note(`${a.name} (${a.profile}, q ${a.qs === 'tune' ? `tune ${a.q}` : a.q}, ${a.level}): AI side won ${S[i].k} of ${S[i].d} decided = ${pct(S[i].rate)} [${pct(S[i].ci[0])}, ${pct(S[i].ci[1])}], drew ${S[i].drew}, other ${S[i].other}, ${S[i].turns.toFixed(1)} turns mean; answered ${S[i].ans}, fell back ${S[i].fb} (${Object.entries(S[i].fbs).map(([k, v]) => `${k} ${v}`).join(', ') || 'none'}); plan at most ${S[i].plan} frames, an answer waited at most ${S[i].wait}`));
  arms.forEach((a, i) => t.note(`${a.name} reasons: ${top(S[i].fds)}${Object.keys(S[i].ue).length ? `; status effects left to the native AI (x: beside a hit, n: no hit): ${top(S[i].ue)}` : ''}`));
  const cmp = [];
  for (let i = 1; i < arms.length; i++) {
    let up = 0, down = 0;
    for (let j = 0; j < Math.min(rows[0].length, rows[i].length); j++) {
      const wa = rows[0][j].res === 'lost', wb = rows[i][j].res === 'lost';
      if (wb && !wa) up++;
      if (wa && !wb) down++;
    }
    const sh = mirrorShare({ k: S[i].k, d: S[i].d }, { k: S[0].k, d: S[0].d });
    const pc = wilson(up, up + down);
    cmp.push({ a: arms[0].name, b: arms[i].name, diff: S[i].rate - S[0].rate, share: sh.share, ci: sh.ci, up, down, pci: pc });
    t.note(`${arms[i].name} over ${arms[0].name}: ${((S[i].rate - S[0].rate) * 100).toFixed(1)} pp; share ${pct(sh.share)} [${pct(sh.ci[0])}, ${pct(sh.ci[1])}]; paired: only ${arms[i].name} won ${up}, only ${arms[0].name} won ${down} (${pct(up / Math.max(1, up + down))} [${pct(pc[0])}, ${pct(pc[1])}])`);
  }
  writeFileSync(join(dir, `${REC.id}-${mode}-${arms.map((a) => a.name).join('-')}-s${seeds.join('_')}-n${n}-summary.json`),
    JSON.stringify({ rom: REC.id, engine: ENGINE, mode, player, seeds, n, code, arms, sums: S, cmp, at: new Date().toISOString() }, null, 1));
  S.forEach((s, i) => {
    t.check(`${arms[i].name}: ${n * seeds.length} battles, none crashed, stuck or ending otherwise`, s.n === n * seeds.length && s.other === 0, `${s.n} battles, ${s.other} other`);
    t.check(`${arms[i].name}: the hook never had an error`, s.err === 0, `${s.err} battles with an error`);
    t.check(`${arms[i].name}: the plan fits the timeout (${timeout} frames) and no answer timed out`, s.plan <= timeout && !Object.keys(s.fbs).some((k) => /timeout/.test(k)), `plan ${s.plan}, fallbacks ${JSON.stringify(s.fbs)}`);
  });
  if (process.env.COOP_T4_GATE === '1') {
    const g = cmp[cmp.length - 1];
    t.check(`gate: ${g.b} at least ${g.a} with the share's lower bound above 50 %`, g.diff >= 0 && g.ci[0] > 0.5, `share ${pct(g.share)} [${pct(g.ci[0])}, ${pct(g.ci[1])}]`);
  }
}

export default async function (t, states) {
  if (MODE === 'doubles') return doubles(t, states);
  if (MODE === 't4') return t4(t, states);
  const e0 = await startEmu('extreme-plus-singles-strength-table');
  let table;
  try { table = await trainers(e0); } finally { await e0.close(); }
  const r = rng(SEED);
  const games = [];
  for (let i = 0; i < N; i++) games.push({ i, trainer: table[Math.floor(r() * table.length)].id, seed: Math.floor(r() * 2 ** 32) });
  const t0 = Date.now();
  const out = join(LOCAL, `extreme-plus-singles-strength-${REC.id}-s${SEED}-n${N}.json`); // one file per seed set
  let prev = null;
  if (!ARMS.includes('native')) {
    try { prev = JSON.parse(readFileSync(out, 'utf8')); } catch { prev = null; }
    if (!prev || prev.seed !== SEED || prev.n !== N || !prev.rows?.native?.length) throw new Error(`COOP_EXTREME_PLUS_SINGLES_STRENGTH_ARMS=x2 needs a full reading of seed ${SEED}, N ${N} in ${out}`);
  }
  if (!ARMS.includes('x2')) {
    // COOP_EXTREME_PLUS_SINGLES_STRENGTH_ARMS=native: the baseline alone, kept for the x2-only readings of this seed set. A reading of the same seed
    // set with crashed battles is repaired: only those battles run again (native vs native is deterministic per seed)
    let old = null;
    try { old = JSON.parse(readFileSync(out, 'utf8')); } catch { old = null; }
    const redo = old && old.seed === SEED && old.n === N && old.rows?.native?.length === N ? old.rows.native.map((x, i) => (x.res === 'crash' ? i : -1)).filter((i) => i >= 0) : [];
    let nat;
    if (redo.length) {
      const again = await arm('native', 'native', redo.map((i) => games[i]), states.littleroot);
      nat = old.rows.native.slice();
      redo.forEach((i, k) => { nat[i] = again[k]; });
      t.note(`repaired ${redo.length} crashed battles of the last reading`);
    } else nat = await arm('native', 'native', games, states.littleroot);
    writeFileSync(out, JSON.stringify({ rom: REC.id, engine: ENGINE, seed: SEED, n: N, native: summary(nat), rows: { native: nat } }, null, 1));
    t.note(`${REC.id} (${ENGINE}), singles baseline only, seed ${SEED}, N ${N}: ${((Date.now() - t0) / 1000).toFixed(0)} s`);
    t.check(`${N} baseline battles ran, none crashed`, nat.length === N && nat.every((x) => x.res !== 'crash'), `${nat.length}`);
    return;
  }
  const [x2, nat] = await Promise.all([arm('x2', 'x2', games, states.littleroot),
    prev ? prev.rows.native : arm('native', 'native', games, states.littleroot)]);
  const sx = summary(x2), sn = summary(nat);
  // paired: the same trainer and seed in both arms
  let gain = 0, loss = 0;
  for (let i = 0; i < N; i++) {
    const a = x2[i].res === 'lost', b = nat[i].res === 'lost';
    if (a && !b) gain++;
    if (!a && b) loss++;
  }
  const answered = x2.reduce((s, x) => s + (x.answered || 0), 0), fallback = x2.reduce((s, x) => s + (x.fallback || 0), 0);
  const waitMax = Math.max(0, ...x2.map((x) => x.waitMax || 0)), msMax = Math.max(0, ...x2.map((x) => x.msMax || 0));
  const ms = x2.reduce((s, x) => s + (x.msSum || 0), 0) / Math.max(1, x2.reduce((s, x) => s + (x.searches || 0), 0));
  const errs = x2.filter((x) => x.err).map((x) => `${x.trainer}: ${x.err}`);
  const rbBad = x2.reduce((s, x) => s + (x.rbBad || 0), 0);
  const line = (name, s) => `${name}: N=${s.n}, AI side won ${s.ai}, lost ${s.player}, drew ${s.drew}, timeout ${s.timeout}, crash ${s.crash}; AI win rate ${pct(s.rate)} [${pct(s.ci[0])}, ${pct(s.ci[1])}] over ${s.decided} decided; ${s.turns.toFixed(1)} turns mean`;
  t.note(`${REC.id} (${ENGINE}), seed ${SEED}, ${((Date.now() - t0) / 1000).toFixed(0)} s${process.env.COOP_X4_TUNE ? `, tune ${process.env.COOP_X4_TUNE}` : ''}`);
  t.note(line('Extreme+ vs native Extreme', sx));
  t.note(line(`native Extreme vs native Extreme (baseline${prev ? ', from the last full reading' : ''})`, sn));
  t.note(`difference ${((sx.rate - sn.rate) * 100).toFixed(1)} pp; paired: Extreme+ won where native lost ${gain}, the reverse ${loss}`);
  t.note(`hook: answered ${answered}, fell back ${fallback} (the search's own defers included); an answer waited at most ${waitMax} frames; search ${ms.toFixed(2)} ms mean, ${msMax.toFixed(2)} ms max (host time)`);
  const fbs = {};
  for (const x of x2) for (const f of (x.fallbacks || '').split(',').filter(Boolean)) { const [w, c] = f.split(/x(?=\d+$)/); fbs[w] = (fbs[w] || 0) + Number(c || 1); }
  t.note(`fallback reasons: ${Object.entries(fbs).map(([k, v]) => `${k} ${v}`).join(', ') || 'none'}`);
  const f1n = x2.reduce((s, x) => s + (x.f1n || 0), 0);
  const f1 = { n: f1n, mean: x2.reduce((s, x) => s + (x.f1sum || 0), 0) / Math.max(1, f1n), max: Math.max(0, ...x2.map((x) => x.f1max || 0)),
    most: Math.max(0, ...x2.map((x) => x.f1most || 0)), plan: Math.max(0, ...x2.map((x) => x.f1plan || 0)), read: Math.max(0, ...x2.map((x) => x.f1read || 0)) };
  t.note(`slices: ${f1.n} slices, ${f1.mean.toFixed(3)} ms mean, ${f1.max.toFixed(3)} ms max, at most ${f1.most} for one decision (its reads' frame included, at most ${f1.read.toFixed(3)} ms); a plan took at most ${f1.plan} frames`);
  writeFileSync(prev ? out.replace(/\.json$/, `-x2${T4_PROFILE ? `-${T4_PROFILE}` : ''}.json`) : out, JSON.stringify({ rom: REC.id, engine: ENGINE, seed: SEED, n: N, tune: process.env.COOP_X4_TUNE ?? '', x2: sx, native: sn, gain, loss, answered, fallback, waitMax, msMax, ms, fbs, f1, rows: { x2, native: nat } }, null, 1));
  t.check(`${N} battles per arm ran, none crashed`, sx.n === N && sn.n === N && sx.crash === 0 && sn.crash === 0, `${sx.n}/${sn.n}`);
  const stuck = [...x2, ...nat].filter((x) => x.res === 'timeout' && x.sinceTurn >= STUCK);
  t.check(`no softlock: a battle out at ${MAXF} frames was still taking turns`, stuck.length === 0,
    `${sx.timeout} Extreme+ and ${sn.timeout} baseline timeouts${stuck.length ? `; stuck: ${stuck.map((x) => `${x.trainer}/${x.seed} ${x.sinceTurn} frames`).join(', ')}` : ''}`);
  t.check('the hook never had an error, and every answer was the choice executed', errs.length === 0 && rbBad === 0, errs.slice(0, 3).join('; ') || `${rbBad} bad read-backs`);
}
