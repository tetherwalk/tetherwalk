// SPDX-License-Identifier: GPL-3.0-or-later

// several players on one PC. Real portal processes (main.tscn, headless) share one user:// folder and take seats
// (portal/project/seats.gd): the first is seat 1 with today's paths, "Open another window" starts seat 2 with its own files and its own
// Godot log, a third start is seat 3, a fourth is refused (at most 3 windows), and a seat whose process was killed is free again (the
// count survives a crash). No two seats write the same file. COOP_SEATS_PROBE makes main.gd print where its seat writes, hold the seat
// that many ms, then quit. Skips with no Godot. Run by `node --test portal/*.test.mjs`.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const HOLD_MS = 60_000; // longer than the test: every process is killed at the end
const STALE_S = 5; // seats.gd STALE_S: where the system does not list its processes (Windows), a killed seat frees after this

const tmp = mkdtempSync(join(tmpdir(), 'g7-seats-'));
const procs = [];
test.after(() => {
  for (const p of procs) { try { p.kill('SIGKILL'); } catch { /* gone */ } }
  for (const n of [1, 2, 3]) { // the window "Open another window" started is not our child: its pid is in its lock
    const pid = lockPid(n);
    if (pid) { try { process.kill(pid, 'SIGKILL'); } catch { /* gone */ } }
  }
  // Windows keeps a killed process's files locked for a moment (EPERM/EBUSY): retry the cleanup there
  rmSync(tmp, { recursive: true, force: true, maxRetries: 20, retryDelay: 250 });
});

// Godot's user:// for this app under the scratch data folder (Linux XDG_DATA_HOME, Windows APPDATA)
const USER = join(tmp, 'godot', 'app_userdata', 'Tetherwalk');
const lockPid = (n) => {
  const p = join(USER, 'seats', `${n}.lock`);
  for (let i = 0; i < 100; i++) {
    const pid = existsSync(p) ? parseInt(readFileSync(p, 'utf8'), 10) || 0 : 0;
    if (pid) return pid;
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 5);
  }
  return 0;
};

// Starts one portal; resolves with {proc, out()} and a waiter for a line matching a pattern
function start(extra = []) {
  const proc = spawn(GODOT, ['--headless', '--path', PROJECT, '--', ...extra], {
    windowsHide: true,
    env: { ...process.env, XDG_DATA_HOME: tmp, APPDATA: tmp, COOP_SEATS_PROBE: String(HOLD_MS), COOP_PORTAL_LANG: 'en', COOP_PORTAL_CFG: '' },
  });
  procs.push(proc);
  let out = '';
  const waiters = [];
  const feed = (d) => {
    out += d;
    for (const w of [...waiters]) {
      const m = w.re.exec(out);
      if (m) { waiters.splice(waiters.indexOf(w), 1); w.res(m); }
    }
  };
  proc.stdout.on('data', feed);
  proc.stderr.on('data', feed);
  const wait = (re, ms = 60_000) => new Promise((res, rej) => {
    const m = re.exec(out);
    if (m) return res(m);
    const t = setTimeout(() => rej(new Error(`no ${re} in:\n${out}`)), ms);
    waiters.push({ re, res: (x) => { clearTimeout(t); res(x); } });
  });
  const exited = new Promise((res) => proc.on('exit', (code) => res(code)));
  return { proc, wait, exited, out: () => out };
}

// The line a child seat prints. A child made with OS.create_process inherits the parent's output on Linux only; on Windows it
// does not, so the same line is read from the seat's own Godot log (seat N>1: user://seatN/logs/godot.log) when it is not in the output.
async function seatInfo(proc, n, ms = 60_000) {
  const re = seatLine(n);
  const logp = join(USER, `seat${n}`, 'logs', 'godot.log');
  const end = Date.now() + ms;
  let last = '';
  while (Date.now() < end) {
    const m = re.exec(proc.out()) || (existsSync(logp) ? re.exec(readFileSync(logp, 'utf8')) : null);
    if (m) return JSON.parse(m[1]);
    last = proc.out();
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error(`no ${re} in the output or ${logp}:\n${last}`);
}

const seatLine = (n) => new RegExp(`^SEAT ${n} (\\{.*\\})$`, 'm');

test('three windows at most, each seat with its own files, a crashed seat frees itself', { skip: !existsSync(GODOT) && 'no Godot', timeout: 240_000 }, async () => {
  // seat 1's settings exist (Spanish, a UI size): the new seat starts from its language and size, nothing else
  mkdirSync(USER, { recursive: true });
  writeFileSync(join(USER, 'portal.cfg'), '[portal]\n\nlanguage="es"\nui_size="large"\nrom_sha1="0000000000000000000000000000000000000000"\n');
  const before = readFileSync(join(USER, 'portal.cfg'), 'utf8');

  const a = start(['--probe-open']);
  const s1 = JSON.parse((await a.wait(seatLine(1)))[1]);
  await a.wait(/^SEAT_OPEN $/m); // "" = started (else "full" or "failed")
  const s2 = await seatInfo(a, 2); // the new process inherits the first one's output on Linux only; else its own log

  // seat 1 is the portal as it always was
  assert.deepEqual(s1, {
    config: 'user://portal.cfg', crash: 'user://last_session.json', saves: 'user://saves', checkpoints: 'user://checkpoints',
    reports: 'user://reports', backups: 'user://backups', logs: 'user://logs', cover_save: s1.cover_save, tmp: '.tmp',
  });
  assert.match(s1.cover_save, /Tetherwalk[\\/]cover\.sav$/);
  assert.equal(readFileSync(join(USER, 'portal.cfg'), 'utf8'), before, 'seat 1 settings untouched by the second window');

  const c = start();
  const s3 = JSON.parse((await c.wait(seatLine(3)))[1]);

  // a fourth start is refused and ends by itself, writing nothing
  const d = start();
  await d.wait(/^SEAT 0$/m);
  assert.equal(await d.exited, 0);

  // no two seats write the same file
  const all = [s1, s2, s3].flatMap((s, i) => Object.entries(s).filter(([k]) => k !== 'tmp').map(([k, v]) => [`${i + 1}.${k}`, v]));
  const seen = new Map();
  for (const [who, p] of all) {
    for (const [other, q] of seen) assert.ok(!(p === q || p.startsWith(`${q}/`) || q.startsWith(`${p}/`)), `${who} ${p} overlaps ${other} ${q}`);
    seen.set(who, p);
  }
  assert.equal(new Set([s1.tmp, s2.tmp, s3.tmp]).size, 3, 'each seat its own temporary name for the shared libraries');
  assert.equal(s2.config, 'user://seat2/portal.cfg');
  assert.equal(s3.config, 'user://seat3/portal.cfg');

  // the second seat's settings start from seat 1's language and UI size only; its Godot log is in its own folder
  const cfg2 = readFileSync(join(USER, 'seat2', 'portal.cfg'), 'utf8');
  assert.match(cfg2, /language="es"/);
  assert.match(cfg2, /ui_size="large"/);
  assert.doesNotMatch(cfg2, /rom_sha1/);
  assert.ok(existsSync(join(USER, 'seat2', 'logs', 'godot.log')), 'the opened window logs into its own folder');

  // a crash (SIGKILL: no release) frees the seat for the next window
  // The pid in the lock is the one Godot reports (OS.get_process_id). On Windows the spawned executable can be a launcher whose pid
  // differs from the process holding the seat, so the lock's pid is what gets killed, not proc.pid.
  const killedPid = lockPid(3);
  assert.ok(killedPid > 0, 'seat 3 holds a lock');
  if (process.platform === 'linux') assert.equal(killedPid, c.proc.pid);
  c.proc.kill('SIGKILL');
  try { process.kill(killedPid, 'SIGKILL'); } catch { /* gone */ }
  await c.exited;
  if (process.platform !== 'linux') await new Promise((r) => setTimeout(r, (STALE_S + 2) * 1000));
  const e = start();
  await e.wait(seatLine(3));
  const newPid = lockPid(3);
  assert.ok(newPid > 0 && newPid !== killedPid, 'the freed seat is held by a new process');
  if (process.platform === 'linux') assert.equal(newPid, e.proc.pid);
});

test('ROOM trio room card: three seats, one away, one in a battle, waiting text, split play off, "Go on without" by pad', { skip: existsSync(GODOT) ? false : 'no Godot', timeout: 120000 }, () => {
  const data = join(tmp, 'tg8b');
  mkdirSync(data, { recursive: true });
  const env = { ...process.env, XDG_DATA_HOME: data, APPDATA: data, COOP_PORTAL_CFG: join(data, 'portal.cfg'), COOP_PORTAL_LANG: 'en' };
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_trio.gd', '--', 'card'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('ROOM '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > 25, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('ROOM done failed=0')), lines.slice(-3).join('\n'));
});
