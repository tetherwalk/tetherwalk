// SPDX-License-Identifier: GPL-3.0-or-later

// A windowless mGBA emulator: wraps harness/host/coophost (libmgba 0.10.5 + Lua engine) over stdin/stdout.
// Commands run in series inside the process; each returns a promise with the reply.
import { spawn } from 'node:child_process';
import { mkdirSync, writeFileSync, existsSync, rmSync, copyFileSync, renameSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { HOST_NAME, DEFAULT_ROM } from './platform.mjs';
import { gameImage } from './patch.mjs';

export const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..');
export const LOCAL = process.env.COOP_LOCAL ?? join(ROOT, '.local');
export const ROM = process.env.COOP_ROM ?? DEFAULT_ROM;
// A ROM hack: COOP_PATCH=<the hack's IPS/UPS/BPS> runs the bench on COOP_ROM with that patch applied in memory. The host
// gets the patched image over its stdin ("-" as its ROM argument); the image is never written to disk, the ROM file is only read.
export const PATCH = process.env.COOP_PATCH || null;
// The host binary does not depend on the ROM: another ROM's COOP_LOCAL (.local-bpes) falls back to the one built in .local
const hostIn = (dir) => join(dir, 'bin', HOST_NAME);
export const HOST_EXE = process.env.COOP_HOST ?? (existsSync(hostIn(LOCAL)) ? hostIn(LOCAL) : hostIn(join(ROOT, '.local')));
export const LUA_MAIN = join(ROOT, 'lua', 'coop_main.lua');
// Mixed versions: COOP_LUA_A / COOP_LUA_B = another coop_main.lua (an unpacked released package's lua/) for that one client
const luaOf = (name, script) => (script === LUA_MAIN && process.env[`COOP_LUA_${name}`]) || script;
// The bench-only unlock: COOP_BENCH_UNLOCK=<record id> lets the entry point run on a record that is still playable = false
// (lua/lib/romselect.lua playable()). The host loads a one-line script setting the Lua global before the scenario's scripts; a
// player's mGBA never loads it.
export const BENCH_UNLOCK = /^\w+$/.test(process.env.COOP_BENCH_UNLOCK ?? '') ? process.env.COOP_BENCH_UNLOCK : null;

// A modified copy of a supported game: COOP_BENCH_ROM_AS=<record id> runs COOP_ROM, a modified image, the way the app does once its
// check accepts it: a script loaded before the scenario's scripts names the record in COOP_ROM_BASE (lua/lib/romselect.lua find()).
// The bench does not check the image first; the loader's own checks (site bytes, free ROM) stay on.
export const BENCH_ROM_AS = /^\w+$/.test(process.env.COOP_BENCH_ROM_AS ?? '') ? process.env.COOP_BENCH_ROM_AS : null;
const romAsScript = (id) => `COOP_ROM_BASE = "${id}"\n`;

// Between two chunks the harness drains the in-process relay until it is idle (Duo.settle) instead of sleeping, the default
// off Windows. It needs the host's `nodelay` (harness/host/coophost.c: the game's sockets send at once instead of waiting for an ACK
// that comes a wall-clock time later); a host built before it answers =ERR and the pair sleeps as before (Duo.start says so).
// COOP_SLEEP_MS (any value) sleeps instead; COOP_SETTLE=1/0 forces either; a relay outside this process (COOP_SERVER) cannot be drained,
// and neither can one behind TLS (COOP_TLS=1, lib/tlsroom.mjs): its bytes are not counted end to end.
export const TLS_ROOM = process.env.COOP_TLS === '1';
export const SETTLE = process.env.COOP_SETTLE ? process.env.COOP_SETTLE === '1'
  : !process.env.COOP_SLEEP_MS && process.platform !== 'win32' && !process.env.COOP_SERVER && !TLS_ROOM;

// GBA buttons (mGBA key mask)
export const KEY = { A: 1, B: 2, SELECT: 4, START: 8, RIGHT: 16, LEFT: 32, UP: 64, DOWN: 128, R: 256, L: 512 };

const live = new Set();
process.on('exit', () => { for (const e of live) e.proc.kill(); });
// A seed run (play-alone-seed-game, portal/streamer-seed-game.mjs) is started by several portal tests at once with the same COOP_LOCAL: each gets its own emulator
// folder (job<prev><tag><pid>, so game.sav, eval-N.lua and cp/ are its own) and publishes its result with publish()
export function ownJob(tag) {
  const prev = process.env.COOP_JOB;
  process.env.COOP_JOB = `${prev ?? ''}${tag}${process.pid}`;
  const dir = join(LOCAL, `job${process.env.COOP_JOB}`);
  return () => { rmSync(dir, { recursive: true, force: true }); if (prev === undefined) delete process.env.COOP_JOB; else process.env.COOP_JOB = prev; };
}
// Copies a file to its place whole or not at all: a reader (another test's seed) never sees a half-written or missing .sav
export function publish(from, to) {
  const tmp = `${to}.${process.pid}.tmp`;
  copyFileSync(from, tmp);
  renameSync(tmp, to);
}

// Kills the emulators this process started (a case that hangs): only those, never by image name
export function killAll() { for (const e of live) e.proc.kill(); }

// A state saved under another build of the stub (its callback1 is that build's entry: lib/loader.lua stale_entry) is migrated
// the way a checkpoint load of another build is (lib/coop.lua _cp_do_load: patch, install, the soundness check). Without
// it the ROM copy stayed unpatched, the loader refused to install and no command of the mod ran
// (one state of the old stub, another on the new one, every teleport "did not arrive").
// Answers "migrated", or "stale <why>" when that game cannot be run by this build.
const REPATCH = `if not (coop and coop.client) then return "-" end
local loader, env = require("lib.loader"), coop.client.env
local entry = loader.entry()
if not entry then return "-" end
local own = env.mem.read32(require("data.symbols").addr.gMain) == entry
if not own and not loader.stale_entry(env) then return "-" end
local ok, err = loader.patch_rom(env)
if own then return tostring(ok) .. (ok and "" or " " .. tostring(err)) end
if ok then loader.migrate_state(env); ok, err = loader.install(env) end
if ok then ok, err = coop.client:_cp_sound(true) end
return ok and "migrated" or ("stale " .. tostring(err))`;

export class Emu {
  // opts: { name, scripts: [.lua paths], sav: path of the .sav (default .local/<name>.sav) }
  static async start({ name, scripts = [], sav, rom = ROM } = {}) {
    if (!existsSync(rom)) throw new Error(`the ROM does not exist (${rom}); set COOP_ROM`);
    if (PATCH && !existsSync(PATCH)) throw new Error(`the patch does not exist (${PATCH}); check COOP_PATCH`);
    if (!existsSync(HOST_EXE)) throw new Error(`${HOST_EXE} is missing; run sh harness/build.sh`);
    mkdirSync(LOCAL, { recursive: true });
    const e = new Emu(name);
    e.client = scripts.includes(LUA_MAIN); // the full client runs here (lua/coop_main.lua): load() re-patches through it
    // a parallel job (COOP_JOB=k, set by run.mjs / story-sweep.mjs --jobs) keeps its files in its own folder
    e.dir = join(LOCAL, ...(process.env.COOP_JOB ? [`job${process.env.COOP_JOB}`] : []), name);
    mkdirSync(e.dir, { recursive: true });
    // without its own .sav, each start begins with a blank flash (a save from an earlier test does not count)
    e.sav = sav ?? join(e.dir, 'game.sav');
    if (!sav) rmSync(e.sav, { force: true });
    // windowsHide: no window on screen
    const image = PATCH ? gameImage(rom, PATCH) : null; // throws the applier's refusal (wrong ROM, damaged patch) before spawning
    if (BENCH_UNLOCK && scripts.length) {
      const unlock = join(e.dir, 'bench-unlock.lua');
      writeFileSync(unlock, `COOP_BENCH_UNLOCK = "${BENCH_UNLOCK}"\n`);
      scripts = [unlock, ...scripts];
    }
    if (BENCH_ROM_AS && scripts.length) {
      const as = join(e.dir, 'bench-rom-as.lua');
      writeFileSync(as, romAsScript(BENCH_ROM_AS));
      scripts = [as, ...scripts];
    }
    e.proc = spawn(HOST_EXE, [image ? '-' : rom, e.sav, ...scripts.map((s) => luaOf(name, s))], { windowsHide: true, stdio: ['pipe', 'pipe', 'pipe'] });
    live.add(e);
    e.proc.stdin.on('error', () => {});
    if (image) { e.proc.stdin.write(`${image.length}\n`); e.proc.stdin.write(image); }
    e.proc.stderr.on('data', (d) => { e.stderr += d; });
    let buf = '';
    e.proc.stdout.on('data', (d) => {
      buf += d.toString('utf8');
      let i;
      while ((i = buf.indexOf('\n')) >= 0) { e._line(buf.slice(0, i).replace(/\r$/, '')); buf = buf.slice(i + 1); }
    });
    e.exited = new Promise((res) => e.proc.on('exit', (code) => { live.delete(e); e.dead = true; e._failAll(`emulator ${name} ended (code ${code})`); res(code); }));
    await e._reply(); // "=OK ready ..." after loading the ROM and the startup scripts
    // netbytes: the host's `frames` also waits for the bytes written to the game and reports what the game wrote
    if (SETTLE || TLS_ROOM) { const r = await e.cmd('nodelay').catch(() => null); e.nodelay = r !== null; e.netbytes = /\bnetbytes\b/.test(r ?? ''); }
    return e;
  }

  constructor(name) {
    this.name = name;
    this.logs = [];       // all the LOG lines (text without the prefix)
    this.stderr = '';
    this.waiters = [];
    this.dead = false;
    this.evalSeq = 0;
    this.frame = 0;
  }

  _line(line) {
    if (line.startsWith('LOG ') && /\[mgba\] Jumped to invalid address/.test(line)) {
      // the game ran off the rails: the core prints this on every instruction from then on (hundreds of MB in a minute)
      if (!this.crashed) { this.crashed = true; this.logs.push(line.slice(4)); }
    } else if (line.startsWith('LOG ')) {
      // the client's debug and notice lines carry a prefix the portal reads (log only / the notice bubble); the scenarios see the text itself
      this.logs.push(line.slice(4).replace(/^@@coop-(?:debug|notice) /, ''));
      if (process.env.COOP_VERBOSE && !line.startsWith('LOG __EVAL__')) console.log(`  [${this.name}] ${line.slice(4)}`);
    } else if (line.startsWith('=')) {
      const w = this.waiters.shift();
      if (w) w.resolve(line);
    }
  }

  _failAll(msg) { for (const w of this.waiters.splice(0)) w.reject(new Error(msg)); }

  _reply() { return new Promise((resolve, reject) => { if (this.dead) reject(new Error('emulator ended')); else this.waiters.push({ resolve, reject }); }); }

  // A run by keys alone (harness/walkthrough.mjs without WALK_HELP, harness/lib/keys-only.mjs): from `seal` on, every way the
  // harness has to write into the game is refused out loud. Memory writes are the host's w8/w16/w32, a state loaded replaces
  // the memory, and Lua runs in the game's interpreter, so only the reads named in `reads` (strings or patterns) are run.
  seal(reads) { this.reads = reads; }

  _refuse(what) {
    console.log(`KEYS ONLY: ${this.name}: refused ${what}`);
    process.exitCode = 1;
    throw new Error(`KEYS ONLY: ${this.name}: the walk tried to write into the game: ${what}`);
  }

  async cmd(line) {
    if (this.reads && (/^(w8|w16|w32|load)\b/.test(line) || (/^luaf\b/.test(line) && !this.reading))) this._refuse(line.slice(0, 80));
    if (/^(luaf|load|reset)\b/.test(line)) this.dirty = true; // Lua ran: the game may have written to its sockets (Duo.flush)
    const p = this._reply();
    this.proc.stdin.write(line + '\n');
    const r = await p;
    if (r.startsWith('=ERR')) throw new Error(`${this.name}: ${line} -> ${r}`);
    return r.slice(4).trim();
  }

  // `frame` counts the frames run: it is the clock of the simulated network (netsim.mjs). In a pair with settle (`net`, set by
  // NetSim.portFor) frames run here are settled like a chunk of Duo.step (Duo.solo)
  frames(n) { return this.net?.duo ? this.net.duo.solo(this, n) : this.runFrames(n); }
  // The command itself. With `net` the host first waits until the game's sockets have received every byte the
  // proxy wrote to them (" port:bytes"), and its reply says how many bytes each of the game's sockets wrote, all of it
  async runFrames(n) {
    const r = await this.cmd(`frames ${n}${this.net ? this.net.needs(this) : ''}`);
    this.frame += n;
    if (this.net) {
      this.net.setWrote(this, r); this.dirty = false;
      if (/ late=/.test(r) && !this.warnedLate) { this.warnedLate = true; console.log(`  note: ${this.name}'s host waited 2 s for bytes the proxy wrote and went on without them (frames ${n}${this.net.needs(this)} -> ${r})`); }
    }
    return r.split(' ')[0];
  }
  keys(mask) { return this.cmd(`keys ${mask.toString(16)}`); }
  // Presses a button (or several with |) `hold` frames and waits `wait` more. Deterministic: it counts frames, not time.
  async press(mask, hold = 4, wait = 8) {
    await this.keys(mask); await this.frames(hold); await this.keys(0); await this.frames(wait);
  }
  async r8(a) { return Number(await this.cmd(`r8 ${a.toString(16)}`)); }
  async r16(a) { return Number(await this.cmd(`r16 ${a.toString(16)}`)); }
  async r32(a) { return Number(await this.cmd(`r32 ${a.toString(16)}`)); }
  async rr(a, n) { return Buffer.from(await this.cmd(`rr ${a.toString(16)} ${n}`), 'hex'); }
  w8(a, v) { return this.cmd(`w8 ${a.toString(16)} ${v.toString(16)}`); }
  w16(a, v) { return this.cmd(`w16 ${a.toString(16)} ${v.toString(16)}`); }
  w32(a, v) { return this.cmd(`w32 ${a.toString(16)} ${v.toString(16)}`); }
  save(path) { return this.cmd(`save ${path}`); }
  // A state holds RAM, not the ROM copy: one saved with the patch on runs our stub from its first frame, and a fresh host's ROM
  // copy is unpatched (the game resets within 60 frames). With the client on, its loader writes the
  // ROM part again before any frame runs, as a checkpoint load does (lib/loader.lua patch_rom); a state taken without the patch
  // (the boot states) is left alone; one taken under another build of the stub is migrated (REPATCH above).
  // this.repatched: '-' (not needed), the loader's answer, or 'migrated'. A stale state this build cannot run throws STALE_STATE.
  async load(path) {
    const r = await this.cmd(`load ${path}`);
    if (this.client) this.repatched = await this.lua(REPATCH);
    if (this.repatched?.startsWith('stale')) throw new Error(`STALE_STATE: ${path} was saved under another build of the stub and does not migrate (${this.repatched.slice(6)})`);
    return r;
  }
  shot(path) { mkdirSync(dirname(path), { recursive: true }); return this.cmd(`shot ${path}`); }
  reset() { return this.cmd('reset'); }

  // Runs Lua in the same interpreter as the game's scripts (emu, console, coop...). `code` is a function body:
  // if it does `return v`, tostring(v) is returned. A Lua error throws an exception.
  async lua(code) {
    if (this.reads && !this.reads.some((r) => (typeof r === 'string' ? r === code : r.test(code)))) this._refuse(`Lua ${code.slice(0, 80)}`);
    const id = ++this.evalSeq;
    const path = join(this.dir, `eval-${id % 4}.lua`);
    writeFileSync(path, `local ok, res = pcall(function()\n${code}\nend)\nconsole:log("__EVAL__ ${id} " .. (ok and "ok " or "err ") .. tostring(res))\n`);
    const from = this.logs.length;
    this.reading = true; // cmd checks the flag before its first await
    const ran = this.cmd(`luaf ${path}`);
    this.reading = false;
    await ran;
    const line = this.logs.slice(from).find((l) => l.startsWith(`__EVAL__ ${id} `));
    if (!line) throw new Error(`${this.name}: Lua returned no result`);
    const [, , status, ...rest] = line.split(' ');
    if (status !== 'ok') throw new Error(`${this.name}: Lua error: ${rest.join(' ')}`);
    return rest.join(' ');
  }

  // Advances `step` frames at a time until `pred()` (async) returns true or `max` runs out.
  async until(pred, { max = 600, step = 10 } = {}) {
    for (let used = 0; used <= max; used += step) {
      if (await pred()) return used;
      await this.frames(step);
    }
    return -1;
  }

  logsSince(i) { return this.logs.slice(i); }
  hasLog(re, from = 0) { return this.logs.slice(from).some((l) => re.test(l)); }

  async close() {
    if (this.dead) return;
    try { this.proc.stdin.write('quit\n'); } catch { /* already closed */ }
    const t = setTimeout(() => this.proc.kill(), 3000);
    await this.exited;
    clearTimeout(t);
  }
}
