#!/usr/bin/env node
// SPDX-License-Identifier: GPL-3.0-or-later

import { existsSync, readFileSync, appendFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const argv = process.argv.slice(2);

// The supervisor: one child process per batch of cases (a long run in one node process runs out of heap after ~1600 cases);
// the output file makes every batch resume where the last one stopped. Exit code 3 of a child = more cases remain.
if (!argv.includes('--inproc')) {
  const { spawn } = await import('node:child_process');
  const { trackChild } = await import('./lib/benchlock.mjs'); // a killed supervisor stops its children (the process tree)
  const { redoOnce } = await import('./lib/sweep-redo.mjs');
  const sid = argv[0] && !argv[0].startsWith('--') ? argv[0] : 'bpee';
  const sdir = process.env.COOP_LOCAL ?? join(ROOT, sid === 'bpee' ? '.local' : `.local-${sid}`);
  const childArgv = redoOnce(argv, join(sdir, `story-sweep-${sid}${process.env.COOP_SWEEP_TAG ? `-${process.env.COOP_SWEEP_TAG}` : ''}.txt`));
  const batch = argv.includes('--batch') ? argv[argv.indexOf('--batch') + 1] : '150';
  const N = argv.includes('--list') ? 1 : Math.max(1, Number(argv.includes('--jobs') ? argv[argv.indexOf('--jobs') + 1] : process.env.COOP_JOBS ?? 1));
  const slot = async (k) => {
    for (;;) {
      const extra = N > 1 ? ['--slice', `${k}/${N}`] : [];
      const env = { ...process.env, COOP_PARENT_PID: String(process.pid), ...(N > 1 ? { COOP_JOB: String(k) } : {}) };
      const code = await new Promise((res) => trackChild(spawn(process.execPath, ['--max-old-space-size=4096', fileURLToPath(import.meta.url), ...childArgv, '--inproc', '--batch', batch, ...extra], { stdio: 'inherit', windowsHide: true, env })).on('exit', (c) => res(c ?? 1)));
      if (code !== 3) return code;
    }
  };
  const codes = await Promise.all(Array.from({ length: N }, (_, i) => slot(i + 1)));
  process.exit(codes.find((c) => c !== 0) ?? 0);
}
const flag = (n) => argv.includes(n);
const opt = (n, d = null) => { const i = argv.indexOf(n); return i >= 0 ? argv[i + 1] : d; };
const id = argv[0] && !argv[0].startsWith('--') ? argv[0] : 'bpee';

// the ROM and the bench folder of this id, before the harness libraries read them
const { loadGame, readRoms } = await import('../tools/story-lib.mjs');
const rec = readRoms().find((r) => r.id === id);
if (!rec) { console.error(`unknown id ${id}`); process.exit(2); }
const g = loadGame(id);
if (g.romPath) process.env.COOP_ROM = g.romPath; // a hack image has none: $COOP_ROM + $COOP_PATCH stay
process.env.COOP_LOCAL ??= join(ROOT, id === 'bpee' ? '.local' : `.local-${id}`);
const LOCAL = process.env.COOP_LOCAL;
const { scan } = await import('../tools/story-scan.mjs');
const { planRow } = await import('../tools/story-pre.mjs');
const { runCase, ORDERS, MENU_ORDERS, NETS, caseName } = await import('./lib/story-case.mjs');
const { answersFor } = await import('./lib/story-answers.mjs');
const { ensureStates } = await import('./lib/boot.mjs');
const { killAll } = await import('./lib/emu.mjs');

const TAG = process.env.COOP_SWEEP_TAG ? `-${process.env.COOP_SWEEP_TAG}` : ''; // a separate output file (for NPC A/B runs)
const OUT = join(LOCAL, `story-sweep-${id}${TAG}.txt`);
const SUMMARY = join(LOCAL, `story-sweep-${id}${TAG}-summary.txt`);
const { acquireSlots, watchParent } = await import('./lib/benchlock.mjs');
watchParent(); // the supervisor was killed hard: stop too (the emulators die with this process)

// ---- the cases
const hex = (n) => `0x${n.toString(16).padStart(8, '0')}`;
const label = (r) => r.label ?? `${hex(r.addr)}@${r.mapKey}`;
const both = (os) => os.flatMap((o) => Object.keys(NETS).map((n) => ({ order: o, netKey: n, name: caseName(o, n) })));
const ALL_ORDERS = both(ORDERS), MENU_ALL = both(MENU_ORDERS);
const wanted = opt('--orders') ? new Set(opt('--orders').split(',')) : null;
const orderSet = wanted ? [...ALL_ORDERS, ...MENU_ALL].filter((o) => wanted.has(o.name))
  : flag('--menus') ? MENU_ALL.filter((o) => o.netKey === '0') : ALL_ORDERS;

const res = scan(g);
let rows = res.rows.filter((r) => r.core && (flag('--frontier') || !/^BattleFrontier/.test(r.map)));
// Gender scripts: the scripts with `checkplayergender` (14 uses in FireRed's 11 scripts), played with COOP_SIBLINGS=mixed
// (harness/lib/story-case.mjs: B the girl, the rule siblings "mixed"). The ones the scan keeps as story rows are marked; the others (plain
// talks that write no shared state) are added as rows named <map>_<src><n>. `--only gender` selects them all.
if (process.env.COOP_SIBLINGS === 'mixed') {
  const { mapRoots, analyse } = await import('../tools/story-lib.mjs');
  const seen = new Set();
  for (const map of g.maps) for (const r of mapRoots(g, map)) {
    if (seen.has(r.addr)) continue;
    seen.add(r.addr);
    if (!(analyse(g, r.addr).ops.get('checkplayergender') ?? 0)) continue;
    const have = rows.find((q) => q.addr === r.addr);
    if (have) { have.gender = true; continue; }
    const f = analyse(g, r.addr);
    rows.push({ ...r, map: map.name, mapKey: map.key, f, core: true, gender: true, sharedWrites: [], reasons: [], family: 'G1', risk: 'OK', today: 'plain talk',
      x: { names: new Set(), ui: new Set(), yesno: 0, multi: 0, givemon: false, items: 0, removeitem: 0, money: 0, trainers: 0, wild: false, warps: 0, movePlayer: false, naming: false, heal: false },
      label: `${map.name}_${r.src}${r.key.split(/[:]/)[1]}` });
  }
}
// a frame row's pre-state holds its var off the trigger value: the values that start the map's other frame scripts are taken
// (Littleroot's truck: intro state 1 + 1 = 2 is the other gender's truck scene; Brendan's house: 5 + 1 = 6 is the gym report)
for (const r of rows) if (r.src === 'frame') r.busy = res.rows.filter((q) => q.src === 'frame' && q.mapKey === r.mapKey && q.var === r.var).map((q) => q.val);
// any other row on a map with frame scenes: the same lists by var, so its pre-state does not leave a frame var on a scene's value
// (Celio's room and the Four Island rival scene start when the player arrives with the var at 0)
for (const r of rows) {
  if (r.src === 'frame') continue;
  r.frameVars = {};
  for (const q of res.rows) if (q.src === 'frame' && q.mapKey === r.mapKey) (r.frameVars[q.var] ??= []).push(q.val);
}
const only = opt('--only');
const { walkerRows } = await import('../tools/npc-rows.mjs');
const walkerOf = walkerRows(g, rows); // row label -> local ids of the self-moving actors its scene uses
const prior = existsSync(OUT) ? readFileSync(OUT, 'utf8').split('\n').filter(Boolean) : [];
const doneKey = new Map(); // "label|order" -> line
for (const l of prior) { const [st, lb, od] = l.split(' '); doneKey.set(`${lb}|${od}`, st); }
let jobs = [];
const flagged = (r) => r.reasons.length > 0;
if (only === 'failed' || only === 'harness') {
  const bad = new Set(prior.filter((l) => l.startsWith('fail ') && (only === 'failed' || l.split(' ')[3].startsWith('HARNESS'))).map((l) => l.split(' ').slice(1, 3).join('|')));
  for (const r of rows) for (const o of orderSet) if (bad.has(`${label(r)}|${o.name}`)) jobs.push({ r, o });
} else if (flag('--menus') && !only) {
  for (const r of rows) if ((r.family === 'F1b' || r.family === 'F1c') && r.f?.menus?.length) for (const o of orderSet) jobs.push({ r, o });
} else if (only === 'gender') {
  for (const r of rows.filter((q) => q.gender)) for (const o of orderSet) jobs.push({ r, o });
} else if (only === 'walkers') {
  for (const r of rows.filter((q) => walkerOf.has(label(q)))) for (const o of orderSet) jobs.push({ r, o });
} else if (only && only !== 'flagged') {
  const names = new Set(only.split(','));
  for (const r of rows.filter((q) => names.has(label(q)))) for (const o of orderSet) jobs.push({ r, o });
  if (!jobs.length) { console.error(`no story row labelled ${only}`); process.exit(2); }
} else {
  const triage = !flag('--full') && !wanted;
  for (const r of rows) {
    if (flagged(r)) for (const o of orderSet.filter((q) => !triage || q.name === 'O1@0')) jobs.push({ r, o });
    else if (flag('--all')) for (const o of orderSet.filter((q) => q.order.id === 'O1' && q.netKey === '0' || q.order.id === 'O2' && q.netKey === '0')) jobs.push({ r, o });
  }
}
const chapterKey = (r) => r.mapKey.split('.').map((n) => n.padStart(3, '0')).join('.');
jobs.sort((a, b) => chapterKey(a.r).localeCompare(chapterKey(b.r)) || label(a.r).localeCompare(label(b.r)) || a.o.name.localeCompare(b.o.name));
if (opt('--limit')) jobs = jobs.slice(0, Number(opt('--limit')));
let todo = jobs.filter((j) => flag('--redo') || !doneKey.has(`${label(j.r)}|${j.o.name}`));
// --slice k/N: this child's share, split by a hash of the case name (stable while other children finish cases)
if (opt('--slice')) {
  const [k, n] = opt('--slice').split('/').map(Number);
  const h = (str) => { let x = 2166136261; for (const c of str) x = Math.imul(x ^ c.charCodeAt(0), 16777619) >>> 0; return x; };
  todo = todo.filter((j) => h(`${label(j.r)}|${j.o.name}`) % n === k - 1);
}
console.error(`story-sweep ${id}: ${jobs.length} cases selected, ${todo.length} to play (${jobs.length - todo.length} already in ${OUT})`);
if (flag('--list')) { for (const j of todo) console.log(`${label(j.r)} ${j.o.name}`); process.exit(0); }
if (!todo.length) { summarise(); process.exit(0); }

// ---- the bench lock: one slot per emulator network (harness/lib/benchlock.mjs; never breaks another worker's lock)
let held = false, releaseSlot = null;
async function acquire() {
  if (flag('--no-lock')) return;
  releaseSlot = await acquireSlots(1, { poll: 20000 });
  held = true;
}
function release() { if (held) { releaseSlot(); held = false; } }
process.on('exit', release);
for (const s of ['SIGINT', 'SIGTERM']) process.on(s, () => { killAll(); release(); process.exit(130); });

// ---- the run
mkdirSync(LOCAL, { recursive: true });
const states = await ensureStates();
const chunkMs = Number(opt('--chunk', 90)) * 60000;
const batchN = Number(opt('--batch', 1e9));
const t0 = Date.now();
let chunkStart = 0, n = 0, failN = 0;
// a row reached only through another row's scene (story-answers `via`: the Contest Hall's, through the receptionist): that row's
// case, checked for this row's payload; the line keeps this row's name
const viaOf = (r) => {
  const v = answersFor(label(r)).via;
  if (!v) return null;
  const vr = rows.find((q) => label(q) === v.label);
  if (!vr) throw new Error(`${label(r)}: its via row ${v.label} is not in the scan`);
  const p = planRow(g, vr);
  return { row: vr, plan: { ...p, payload: v.payload, how: `via:${v.label}/${p.how}` } };
};
for (const { r, o } of todo) {
  if (!held) { await acquire(); chunkStart = Date.now(); }
  const via = viaOf(r);
  const plan = via?.plan ?? planRow(g, r);
  const lb = label(r);
  let out;
  const timer = setTimeout(killAll, 360000); // a case that hangs: kill only the emulators this process started
  try {
    out = await runCase({ g, row: via?.row ?? r, plan, order: o.order, netKey: o.netKey, states, walkers: walkerOf.get(label(via?.row ?? r)) ?? null });
  } catch (x) {
    out = { status: 'fail', code: `HARNESS:${String(x.message).split('\n')[0].slice(0, 400).replaceAll(' ', '_')}`, detail: '', frames: 0, secs: 0 };
  } finally { clearTimeout(timer); }
  const line = `${out.status} ${lb} ${o.name} ${out.code} ${out.frames} ${out.secs.toFixed(0)}s ${r.family} ${plan.how}${out.detail ? ` | ${out.detail.slice(0, 160)}` : ''}`;
  appendFileSync(OUT, `${line}\n`);
  n++;
  if (out.status === 'fail') { failN++; console.log(line); }
  if (n % 25 === 0) console.error(`  ${n}/${todo.length} played, ${failN} failures, ${((Date.now() - t0) / 60000).toFixed(0)} min`);
  if (held && Date.now() - chunkStart > chunkMs) release(); // let another worker use the bench between chunks
  if (n >= batchN && n < todo.length) { release(); summarise(); process.exit(3); } // the supervisor starts the next batch
}
release();
summarise();
console.error(`story-sweep ${id}: ${n} cases in ${((Date.now() - t0) / 60000).toFixed(1)} min, ${failN} failures; summary in ${SUMMARY}`);

// ---- the summary: counts per family and reason code over the whole file
function summarise() {
  if (!existsSync(OUT)) return;
  const lines = readFileSync(OUT, 'utf8').split('\n').filter(Boolean);
  const famOf = new Map(res.rows.map((r) => [label(r), r.family]));
  const last = new Map();
  for (const l of lines) { const p = l.split(' '); last.set(`${p[1]}|${p[2]}`, p); } // the last line per case wins
  const byFam = {}, byCode = {}, byRow = new Map();
  let secs = 0;
  for (const p of last.values()) {
    const [st, lb, od, code, , s] = p, fam = famOf.get(lb) ?? p[6] ?? '?';
    byFam[fam] ??= { pass: 0, fail: 0, skip: 0 };
    byFam[fam][st] = (byFam[fam][st] ?? 0) + 1;
    secs += parseInt(s, 10) || 0;
    if (st !== 'pass') {
      const cats = code.startsWith('HARNESS') ? ['HARNESS:teleport'] : [...new Set(code.split(',').map((c) => c.replace(/^(NO_OUTCOME|FLAG_DIFF|VAR_DIFF|NPC_DIFF)[:].*/, '$1').replace(/^(WAIT_STUCK|SOFTLOCK)@[0-9a-f]+.*/, '$1').replace(/:[AB]$/, '')))];
      for (const c of cats) { const k = `${st} ${c}`; byCode[k] = (byCode[k] ?? 0) + 1; }
    }
    if (st === 'fail') (byRow.get(lb) ?? byRow.set(lb, []).get(lb)).push(`${od} ${code}`);
  }
  let s = `story-sweep ${id}: ${last.size} cases, ${(secs / 60).toFixed(0)} min of case time\n\nper family (pass / fail / skip)\n`;
  for (const [f, v] of Object.entries(byFam).sort()) s += `  ${f.padEnd(4)} ${v.pass} / ${v.fail} / ${v.skip}\n`;
  s += '\nper reason code\n';
  for (const [k, v] of Object.entries(byCode).sort((a, b) => b[1] - a[1])) s += `  ${String(v).padStart(5)}  ${k}\n`;
  s += `\nfailing rows: ${byRow.size}\n`;
  for (const [lb, v] of [...byRow.entries()].sort()) s += `  ${lb}: ${v.length} cases; ${v[0]}\n`;
  writeFileSync(SUMMARY, s);
}
