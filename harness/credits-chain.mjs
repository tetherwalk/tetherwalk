#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

// The credits chain's stretch runner: "can a pair finish the story without a blocker or a
// lost save?" One stretch = one story-sweep row played in co-op from the previous stretch's two savestates, then the save / quit /
// continue test on the same pair, then a new pair of savestates for the next stretch.
//
//   node harness/credits-chain.mjs <id> --rows                  list the chain table with each row found (or not) in the scan
//   node harness/credits-chain.mjs <id> --stretch <name> --dir D [--budget MIN]   play one stretch, append its result to D/results.jsonl
//   node harness/credits-chain.mjs <id> --summary --dir D [--commit SHA]   write D/summary.md from D/results.jsonl, print the verdict
//                                                               (--commit: the one commit the whole run used, from the scheduled runner)
//
// <id> is rr41, bpee, bpre or bpge. The scheduled runner calls it once per stretch, each under the bench lock.
import { existsSync, mkdirSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const argv = process.argv.slice(2);
const id = argv[0] && !argv[0].startsWith('--') ? argv[0] : 'rr41';
const flag = (n) => argv.includes(n);
const opt = (n, d = null) => { const i = argv.indexOf(n); return i >= 0 ? argv[i + 1] : d; };

const { CHAIN_RR41, CHAIN_BPEE, CHAIN_BPRE, CHAIN_BPGE, flagId, appendResult, readResults, writeSummary, verdict, startStateFor, clearedBy } = await import('./lib/chain.mjs');
const CHAINS = { rr41: CHAIN_RR41, bpee: CHAIN_BPEE, bpre: CHAIN_BPRE, bpge: CHAIN_BPGE };
const chain = CHAINS[id];
if (!chain) { console.error(`no chain for ${id}`); process.exit(2); }
const dir = opt('--dir');

if (flag('--summary')) {
  const results = readResults(dir);
  // the table order, with the stretches that never ran shown as skipped
  const rows = chain.map((c) => results.find((r) => r.id === c.id) ?? { id: c.id, title: c.title, status: 'skipped', secs: 0, code: 'NOT_RUN', where: 'an earlier stretch did not finish', end: c.end });
  const meta = { game: id, date: new Date().toISOString().slice(0, 10), startedAt: Number(opt('--started')) || undefined, endedAt: Date.now(), notes: [] };
  if (opt('--commit')) meta.notes.push(`every stretch ran on commit ${opt('--commit')}`);
  const md = writeSummary(dir, rows, meta);
  console.log(verdict(rows, meta));
  if (flag('--print')) console.log(md);
  process.exit(rows.some((r) => r.status === 'red') ? 1 : 0);
}

const { loadGame, readRoms } = await import('../tools/story-lib.mjs');
const g = loadGame(id);
if (g.romPath) process.env.COOP_ROM = g.romPath;
process.env.COOP_LOCAL ??= join(ROOT, `.local-${id}`);
const { scan } = await import('../tools/story-scan.mjs');
const { planRow } = await import('../tools/story-pre.mjs');
const { runCase, ORDERS } = await import('./lib/story-case.mjs');
const { ensureStates, rrFlag } = await import('./lib/boot.mjs');
const { killAll } = await import('./lib/emu.mjs');
const { walkerRows } = await import('../tools/npc-rows.mjs');
const { pos, posStr, cb2, A: SYM } = await import('./lib/game.mjs');
const { titleCb2 } = await import('./lib/addr.mjs');
const { saveFromMenu, joint, synced } = await import('./scenarios/joint-save.mjs');
const { continueGame } = await import('./scenarios/reset-without-saving.mjs');
const { creditsReached } = await import('./lib/chain-end.mjs');
const badgeId = (c) => flagId(g, c.badge);

// ---- the rows (the sweep's own selection and decoration)
const hex = (n) => `0x${n.toString(16).padStart(8, '0')}`;
const label = (r) => r.label ?? `${hex(r.addr)}@${r.mapKey}`;
const res = scan(g);
const rows = res.rows.filter((r) => r.core);
for (const r of rows) if (r.src === 'frame') r.busy = res.rows.filter((q) => q.src === 'frame' && q.mapKey === r.mapKey && q.var === r.var).map((q) => q.val);
for (const r of rows) {
  if (r.src === 'frame') continue;
  r.frameVars = {};
  for (const q of res.rows) if (q.src === 'frame' && q.mapKey === r.mapKey) (r.frameVars[q.var] ??= []).push(q.val);
}

if (flag('--rows')) {
  for (const c of chain) {
    const r = rows.find((q) => label(q) === c.row);
    // a row with a wild battle (setwildbattle) is no checkpoint: the bench's lead is disobeyed there, the outcome is luck
    console.log(`${c.id.padEnd(13)} ${r ? 'found  ' : 'MISSING'} ${c.row}${r?.f?.wild ? '  WARNING: a wild battle, its outcome is luck on the bench' : ''}`);
  }
  process.exit(0);
}

const name = opt('--stretch');
const idx = chain.findIndex((c) => c.id === name);
if (idx < 0 || !dir) { console.error('usage: credits-chain.mjs <id> --stretch <name> --dir D | --rows | --summary --dir D'); process.exit(2); }
const c = chain[idx];
const budgetMs = Number(opt('--budget', 25)) * 60000;
const stateDir = join(dir, 'states');
mkdirSync(stateDir, { recursive: true });
const t0 = Date.now();
const secs = () => (Date.now() - t0) / 1000;
const finish = (r) => {
  appendResult(dir, { id: c.id, title: c.title, end: !!c.end, secs: secs(), ...r });
  console.log(`${r.status.toUpperCase()} ${c.id} ${r.code ?? ''} ${r.where ?? ''}`.trim());
  process.exit(r.status === 'green' ? 0 : 1);
};

const row = rows.find((r) => label(r) === c.row);
if (!row) finish({ status: 'red', code: 'ROW_MISSING', where: `${c.row} is not in the scan (the table in harness/lib/chain.mjs is stale)` });
const walkerOf = walkerRows(g, rows);
const states = await ensureStates();
const byIdx = readResults(dir).filter((r) => chain.findIndex((x) => x.id === r.id) < idx).sort((a, b) => chain.findIndex((x) => x.id === a.id) - chain.findIndex((x) => x.id === b.id)).reduce((acc, r) => { acc[chain.findIndex((x) => x.id === r.id)] = r; return acc; }, []);
const prev = startStateFor(byIdx, idx);
// the end already reached by the stretch before (Emerald: the champion row plays on to the credits)
const doneBy = c.end ? clearedBy(byIdx, idx) : null;
if (doneBy) finish({ status: 'green', state: byIdx[idx - 1].state, clear: byIdx[idx - 1].clear, detail: `the Hall of Fame and the credits were played in the ${doneBy} stretch: FLAG_SYS_GAME_CLEAR went from unset to set in both games there` });
// fresh (optional, currently unused): the stretch starts from the Littleroot state instead of the last green stretch's
const from = prev && !c.fresh ? { A: prev.A, B: prev.B } : null;

const info = { code: '', where: '', state: null };
const after = async ({ d, codes }) => {
  const out = [];
  const where = async () => `A ${posStr(await pos(d.A))}, B ${posStr(await pos(d.B))}`;
  const snap = async (tag) => {
    try { await d.A.shot(join(dir, 'shots', `${c.id}-${tag}-A.png`)); await d.B.shot(join(dir, 'shots', `${c.id}-${tag}-B.png`)); } catch { /* a dead core has no picture */ }
  };
  if (codes.length) { info.where = await where(); await snap('row'); return out; } // the row itself failed: nothing to save and continue
  // 1. the badge, in both games
  if (c.badge) {
    const bid = badgeId(c);
    const f = [await rrFlag(d.A, bid), await rrFlag(d.B, bid)];
    if (f[0] !== 1 || f[1] !== 1) { out.push('CHAIN_NO_BADGE'); info.where = `badge flag 0x${bid.toString(16)} A ${f[0]} B ${f[1]} after the row; ${await where()}`; await snap('nobadge'); }
  }
  // 2. the end of the story
  if (c.end) {
    const cr = await creditsReached(d, { game: g });
    if (!cr.reached) { out.push('CHAIN_NO_CREDITS'); info.where = `FLAG_SYS_GAME_CLEAR A ${cr.flags[0]} B ${cr.flags[1]} after the Hall of Fame row; ${await where()}`; await snap('nocredits'); }
  }
  // 3. save together, quit, continue: both games resume in the same place
  await d.until(() => synced(d), { max: 1200 });
  const before = [await pos(d.A), await pos(d.B)];
  const flagsBefore = c.badge ? [await rrFlag(d.A, badgeId(c)), await rrFlag(d.B, badgeId(c))] : [];
  const saved = await saveFromMenu(d, d.A);
  const js = [await joint(d.A), await joint(d.B)];
  if (saved.frames < 0 || js[0] < 1 || js[0] !== js[1]) {
    out.push('CHAIN_SAVE');
    info.where = `joint save ${js} (asked ${saved.asked}, ${saved.frames} frames); ${await where()}`;
    await snap('save');
    return out;
  }
  await d.A.reset(); await d.B.reset();
  // A picks CONTINUE; B's own load then follows A's (the pair goes back together), so B may be in the world before its title is
  // looked at: its continue is tried only while it still shows the title (a B stuck at the title fails the position check below)
  const back = [await continueGame(d, d.A), -2];
  { const t = await d.until(async () => (await synced(d)) || (await cb2(d.B)) === titleCb2, { max: 1800 }); if ((await cb2(d.B)) === titleCb2) back[1] = await continueGame(d, d.B); else back[1] = t; }
  await d.until(async () => (await synced(d)) && (await joint(d.A)) === js[0] && (await joint(d.B)) === js[0], { max: 2400 });
  // FireRed and LeafGreen play the Quest Log recap ("Previously on your quest...") on CONTINUE, in the game that shows it: it walks the
  // player through the scenes it recorded (in the League: Lorelei's room, then Bruno's, Agatha's, Lance's) and puts him back where he
  // saved only at its end. Nothing is pressed (a player who watches it); the position check and the next stretch's savestates
  // wait for that end, or a stretch would start inside the recap and its next scene would warp the player away from the row.
  const recapOn = async (e) => (SYM.gQuestLogState ? (await e.r8(SYM.gQuestLogState)) !== 0 : false);
  const recap = await d.until(async () => !(await recapOn(d.A)) && !(await recapOn(d.B)), { max: 3600 });
  await d.step(300);
  const afterPos = [await pos(d.A), await pos(d.B)];
  const same = (a, b) => a && b && a.group === b.group && a.map === b.map && a.x === b.x && a.y === b.y;
  const okSync = await synced(d);
  const flagsAfter = c.badge ? [await rrFlag(d.A, badgeId(c)), await rrFlag(d.B, badgeId(c))] : [];
  if (back[0] < 0 || recap < 0 || !okSync || !same(before[0], afterPos[0]) || !same(before[1], afterPos[1]) || flagsBefore.join() !== flagsAfter.join()) {
    out.push('CHAIN_CONTINUE');
    info.where = `continue ${back} recap ${recap < 0 ? 'still playing' : 'over'} synced ${okSync}; saved at A ${posStr(before[0])} B ${posStr(before[1])}, back at A ${posStr(afterPos[0])} B ${posStr(afterPos[1])}, flags ${flagsBefore} -> ${flagsAfter}`;
    await snap('continue');
    return out;
  }
  // 4. the pair of savestates the next stretch starts from
  const A = join(stateDir, `${c.id}.A.ss0`), B = join(stateDir, `${c.id}.B.ss0`);
  await d.A.save(A); await d.B.save(B);
  info.state = { A, B };
  info.clear = (await creditsReached(d, { game: g })).flags; // the end flag at this stretch's end (clearedBy)
  return out;
};

const timer = setTimeout(() => { killAll(); }, budgetMs);
let out;
try {
  const plan = planRow(g, row);
  out = await runCase({ g, row, plan, order: ORDERS[0], netKey: '0', states, walkers: walkerOf.get(label(row)) ?? null, from, after });
} catch (x) {
  out = { status: 'fail', code: `HARNESS:${String(x.message).split('\n')[0].slice(0, 300).replaceAll(' ', '_')}`, detail: '' };
} finally { clearTimeout(timer); }
if (Date.now() - t0 >= budgetMs && out.status !== 'pass') out = { ...out, code: `BUDGET:${out.code}` };

if (out.status === 'pass' && !info.code) {
  const bad = out.code && out.code !== 'ok';
  if (info.state && !bad) finish({ status: 'green', state: info.state, clear: info.clear, detail: out.detail ?? '' });
}
finish({ status: 'red', code: out.code, where: [info.where, out.detail].filter(Boolean).join(' | ').slice(0, 600) });
