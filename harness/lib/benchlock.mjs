// SPDX-License-Identifier: GPL-3.0-or-later

import { mkdirSync, rmdirSync, readdirSync, existsSync, writeFileSync, readFileSync, statSync, lstatSync, accessSync, constants, rmSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';

// The lock is shared by every worktree of the repository: it lives in a folder of the main checkout (the folder that holds the repository's common .git directory, so a worktree finds the same lock as the main checkout).
function defaultLockDir() {
  const here = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
  try {
    const common = execFileSync('git', ['-C', here, 'rev-parse', '--path-format=absolute', '--git-common-dir'],
      { timeout: 5000, stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim();
    if (common) return join(dirname(common), '.claude', 'bench.lock');
  } catch { /* not a git checkout */ }
  return join(here, '.claude', 'bench.lock');
}
export const LOCK_DIR = process.env.COOP_BENCH_LOCK || defaultLockDir();
export const MAX_SLOTS = Number(process.env.COOP_BENCH_SLOTS ?? 6);
export const ORPHAN_MS = Number(process.env.COOP_BENCH_ORPHAN_MS ?? 5 * 60000);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// When did process `pid` start (ms since the epoch), or null when it does not run / cannot be told.
export function processStart(pid) {
  try {
    if (process.platform === 'win32') {
      const out = execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command',
        `$p = Get-Process -Id ${Number(pid)} -ErrorAction Stop; [DateTimeOffset]::new($p.StartTime).ToUnixTimeMilliseconds()`],
        { windowsHide: true, timeout: 15000, stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim();
      return Number(out) || null;
    }
    const out = execFileSync('ps', ['-o', 'lstart=', '-p', String(pid)], { timeout: 5000, env: { ...process.env, LC_ALL: 'C' }, stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim();
    const t = Date.parse(out);
    return Number.isFinite(t) ? t : null;
  } catch { return null; }
}
export function isAlive(pid) {
  try { process.kill(pid, 0); return true; } catch (e) { return e.code === 'EPERM'; }
}
// The start time of this process, the same way processStart tells it (so a later check compares like with like).
let myStart = null;
const ownStart = () => (myStart ??= processStart(process.pid) ?? (Date.now() - Math.round(process.uptime() * 1000)));

// Is the slot folder stale by the rule above? alive / start / now / orphanMs are replaceable in tests.
export function slotIsStale(dir, { now = Date.now(), alive = isAlive, start = processStart, orphanMs = ORPHAN_MS } = {}) {
  let st;
  try { st = statSync(dir); } catch { return false; } // gone already
  let text = null;
  try { text = readFileSync(join(dir, 'owner'), 'utf8').trim(); } catch { }
  const m = text && text.match(/^(\d+) (\d+)$/);
  if (!m) return now - st.mtimeMs > orphanMs;
  const pid = Number(m[1]), recorded = Number(m[2]);
  if (!alive(pid)) return true;
  const actual = start(pid);
  return actual != null && Math.abs(actual - recorded) > 5000; // the PID was reused by another process
}

export function reclaimStale(slots, opts = {}) {
  let n = 0;
  let names = [];
  try { names = readdirSync(slots); } catch { return 0; }
  for (const k of names) {
    const dir = join(slots, k);
    if (slotIsStale(dir, opts)) { try { rmSync(dir, { recursive: true }); n++; } catch { /* just freed or taken */ } }
  }
  return n;
}

// Only "it is already there" may be waited on: whatever else stops a folder of the lock from being made would never go away.
let pending = 0; // Windows answers EPERM for a moment while a removed folder is still being deleted
const passing = (e) => e.code === 'EEXIST' || e.code === 'ENOENT' || (process.platform === 'win32' && e.code === 'EPERM' && ++pending < 20);
const unusable = (path, e) => new Error(`bench lock: ${path} cannot be used (${e.code ?? e.message})`);
// true when made here; false when it is there already (or went away meanwhile: the next turn tries again)
function claim(dir) {
  try { mkdirSync(dir); return true; }
  catch (e) { if (passing(e)) return false; throw unusable(dir, e); }
}
// what is already there must be a folder this run can write in
function usable(dir) {
  try {
    if (!statSync(dir).isDirectory()) throw Object.assign(new Error('not a folder'), { code: 'ENOTDIR' });
    accessSync(dir, constants.W_OK);
  } catch (e) {
    if (e.code !== 'ENOENT' || lstatSync(dir, { throwIfNoEntry: false })?.isSymbolicLink()) throw unusable(dir, e);
  }
}
function parentReady() {
  const parent = dirname(LOCK_DIR);
  if (!process.env.COOP_BENCH_LOCK) {
    try { mkdirSync(parent, { recursive: true }); } catch (e) { throw unusable(parent, e); }
  } else if (!existsSync(parent)) throw new Error(`bench lock: COOP_BENCH_LOCK is ${LOCK_DIR}, and its folder does not exist`);
}

// Takes `n` slots at once (waiting as long as it takes); returns release(). n = 1 and MAX_SLOTS = 1 behave like the old single lock.
export async function acquireSlots(n, { poll = 5000, log = null } = {}) {
  if (n > MAX_SLOTS) throw new Error(`${n} jobs asked, the bench has ${MAX_SLOTS} slots (COOP_BENCH_SLOTS)`);
  const mine = [];
  const slots = join(LOCK_DIR, 'slots');
  let told = false;
  while (mine.length < n) {
    parentReady();
    if (claim(LOCK_DIR)) claim(slots);
    else usable(LOCK_DIR);
    if (existsSync(slots)) {
      usable(slots);
      const freed = reclaimStale(slots);
      if (freed && log) log(`bench lock: reclaimed ${freed} stale slot(s) of dead runs`);
      let taken = [];
      try { taken = readdirSync(slots); } catch { /* released meanwhile */ }
      for (let k = 1; k <= MAX_SLOTS && mine.length < n; k++) {
        if (taken.includes(String(k))) continue;
        if (!claim(join(slots, String(k)))) continue; // another run was faster
        mine.push(k); taken.push(String(k));
        try { writeFileSync(join(slots, String(k), 'owner'), `${process.pid} ${ownStart()}`); } catch { /* the orphan rule covers it */ }
      }
    }
    if (mine.length < n) {
      // all or nothing: two runs each holding half of what they need would wait for each other for ever
      for (const k of mine.splice(0)) { try { rmSync(join(slots, String(k)), { recursive: true }); } catch { /* gone */ } }
      if (!told && log) { log(`bench busy: waiting for ${n} slot(s)`); told = true; }
      await sleep(poll);
    }
  }
  let released = false;
  const release = () => {
    if (released) return;
    released = true;
    for (const k of mine) { try { rmSync(join(slots, String(k)), { recursive: true }); } catch { /* gone */ } }
    try { rmdirSync(slots); rmdirSync(LOCK_DIR); } catch { /* another run still holds slots */ }
  };
  process.on('exit', release);
  return release;
}

// ---- a killed run stops its children: only PIDs this process started, never by image name
export function killTree(pid) {
  try {
    if (process.platform === 'win32') execFileSync('taskkill', ['/PID', String(pid), '/T', '/F'], { windowsHide: true, stdio: 'ignore', timeout: 15000 });
    else {
      // POSIX: the process and its descendants (found from the PID/PPID table, never by name), children first
      const all = [pid];
      try {
        const table = execFileSync('ps', ['-e', '-o', 'pid=,ppid='], { timeout: 5000, stdio: ['ignore', 'pipe', 'ignore'] }).toString();
        const kids = new Map();
        for (const line of table.split('\n')) {
          const m = line.trim().match(/^(\d+)\s+(\d+)$/);
          if (m) { const l = kids.get(Number(m[2])) ?? []; l.push(Number(m[1])); kids.set(Number(m[2]), l); }
        }
        for (let i = 0; i < all.length; i++) for (const c of kids.get(all[i]) ?? []) if (!all.includes(c)) all.push(c);
      } catch { /* no ps: only the process itself */ }
      for (const p of all.reverse()) { try { process.kill(p, 'SIGKILL'); } catch { /* already gone */ } }
    }
  } catch { /* already gone */ }
}
// Children started by this process: killed with their own children when this process exits or is told to stop.
const kids = new Set();
let hooked = false;
export function trackChild(proc) {
  kids.add(proc);
  proc.on('exit', () => kids.delete(proc));
  if (hooked) return proc;
  hooked = true;
  const stop = () => { for (const p of kids) killTree(p.pid); kids.clear(); };
  process.on('exit', stop);
  for (const s of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(s, () => { stop(); process.exit(130); });
  return proc;
}
// For a child: when the parent that started it is gone (it was killed hard, no handler ran), stop too.
export function watchParent(ppid = Number(process.env.COOP_PARENT_PID), every = 3000) {
  if (!(ppid > 0)) return null;
  const t = setInterval(() => { if (!isAlive(ppid)) process.exit(130); }, every);
  t.unref();
  return t;
}
