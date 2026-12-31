// SPDX-License-Identifier: GPL-3.0-or-later

// Two emulators (A host, B guest) and the room server in this same process, on an ephemeral port of 127.0.0.1.
// The emulators advance in parallel `CHUNK` frames at a time; between chunks the event loop gets an instant
// so network messages circulate (each client only receives when its emulator runs frames).
import { setTimeout as sleep } from 'node:timers/promises';
const SLEEP_MS = process.env.COOP_SLEEP_MS ? Number(process.env.COOP_SLEEP_MS) : undefined;
const OLD_LINUX_SLEEP = 15;
// Turns of the event loop with nothing happening before the relay counts as idle: one hop (game -> leg -> relay -> leg -> game)
// shows up within one turn, so 3 leaves two turns of margin; SETTLE_MAX turns bound a relay that never goes quiet
const SETTLE_IDLE = Number(process.env.COOP_SETTLE_IDLE ?? 3), SETTLE_MAX = 5000;
const turn = () => new Promise((r) => setImmediate(r));
import { mkdirSync, rmSync, existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createServer } from '../../server/server.mjs';
import { Emu, LUA_MAIN, KEY, SETTLE, TLS_ROOM } from './emu.mjs';
import { tlsRoom } from './tlsroom.mjs';
import { pos, holdFrames } from './game.mjs';
import { sym, symsOf, K } from './addr.mjs';
import { NetSim, netConfig } from './netsim.mjs';

// With a simulated network it advances 2 at a time (33 ms): the chunk sets the resolution of the network clock.
// Without it, 6 at a time as always (that already puts up to ~2 chunks, 200 ms, between one writing and the other reading).
const NET = netConfig();
const chunkFor = (net) => Number(process.env.COOP_CHUNK ?? (net ? 2 : 6));
// Frames one message may be held on its way between the two players (both legs, delay + jitter + one stall): the slack a check
// that compares the two games' clocks must add to its 0 ms tolerance
export const NET_SLACK = NET ? Math.ceil((NET.delay + NET.jitter + NET.stallMs) * 60 / 1000) : 0;

// Joint checkpoints on, as the portal has them: the files in .local/<name>/cp/, emptied unless keep
// saved: whether this game has a save on its device, as the portal says it (main.gd _play: rom_library.gd save_info); undefined = not said
export async function checkpointsOn(e, { keep = false, solo = false, saved } = {}) {
  const dir = join(e.dir, 'cp');
  if (!keep) rmSync(dir, { recursive: true, force: true });
  mkdirSync(dir, { recursive: true });
  const root = `${dir.replaceAll('\\', '/')}/`;
  if (root.includes(']==]')) throw new Error(`a path the Lua call cannot carry: ${root}`);
  const said = saved === undefined ? '' : `, saved = ${saved === true}`;
  await e.lua(`coop.checkpoints([==[${root}]==], { solo = ${solo}${said} })`);
}

// Does this .sav hold a saved game: a sector of the two save slots signed at 0xFF8 (portal/project/rom_library.gd holds_game, the
// portal's test; mGBA writes a blank 0xFF flash file as soon as a game starts, so the file existing proves nothing)
const SAVE_SIGNATURES = [0x08012025, 0x01121999];
export function savedOnDisk(path) {
  if (!path || !existsSync(path)) return false;
  const data = readFileSync(path);
  for (let sector = 0; sector < 28; sector++) {
    const at = sector * 0x1000 + 0xff8;
    if (data.length >= at + 4 && SAVE_SIGNATURES.includes(data.readUInt32LE(at))) return true;
  }
  return false;
}

let warnedHost = false;

export const BENCH_RELAY = { maxMsgPerSec: 0 };

export class Duo {
  // savA / savB: the .sav each emulator keeps (a game saved on one run and continued on the next; default a blank flash)
  // checkpoints: joint checkpoints on in both (the portal's default; false = off; 'keep' = on, with the files an earlier run left in cp/, as the portal keeps them between sessions)
  // romB: another ROM of the same family for B (stateB must be a state of that ROM); B's addresses are then its own (B.syms)
  static async start({ stateA, stateB, scripts = [LUA_MAIN], savA, savB, romB, checkpoints = true, net = NET, apart = process.env.COOP_BENCH_APART === '1' } = {}) {
    // net: the simulated network of this pair (a netConfig() object, or null for none); default the process's COOP_NET
    const d = new Duo(net);
    // COOP_SERVER=host:port uses that relay (e.g. a deployed one) instead of starting one in this process
    const [extHost, extPort] = (process.env.COOP_SERVER ?? '').split(':');
    if (extHost) {
      d.serverHost = extHost; d.serverPort = Number(extPort || 7777);
    } else {
      // TLS_ROOM: with the relay image's room code and viewer secret, and reached over TLS as an online room is
      const online = TLS_ROOM ? { codeLength: 6, requireViewKey: true } : {};
      d.srv = createServer({ log: (m) => { d.serverLog.push(m); }, ...BENCH_RELAY, ...online });
      await new Promise((res) => d.srv.server.listen(0, '127.0.0.1', res));
      d.serverHost = '127.0.0.1'; d.serverPort = d.srv.server.address().port;
      if (TLS_ROOM) { d.tls = await tlsRoom(d.srv.onConnection); d.serverPort = d.tls.port; }
    }
    [d.A, d.B] = await Promise.all([Emu.start({ name: 'A', scripts, sav: savA }), Emu.start({ name: 'B', scripts, sav: savB, ...(romB && { rom: romB }) })]);
    if (romB) d.B.syms = symsOf(romB);
    // each emulator talks to the server through its own network leg (simulated or direct): d.portOf(emu)
    d.net = new NetSim(net, d.serverPort, d.serverHost);
    if (d.settles && !(d.A.netbytes && d.B.netbytes)) {
      d.settles = false; d.oldHost = true;
      if (!warnedHost) { warnedHost = true; console.log(`  note: the host lacks \`nodelay\` or its byte counts (built before the host gained it): sleeping ${OLD_LINUX_SLEEP} ms between chunks; sh harness/build.sh links it again`); }
    }
    // settle: the network moves only inside Duo.settle (NetSim.queue), the relay's bytes are counted, and a frame an
    // emulator runs outside step() settles too (Emu.frames -> Duo.solo). Without settle a 1 ms timer pumps the legs, as before.
    if (d.settles) { d.net.queue = true; d.net.duo = d; if (d.srv) d.net.relay(d.srv.server); }
    d.ports = new Map([[d.A, await d.net.portFor(d.A)], [d.B, await d.net.portFor(d.B)]]);
    d.port = d.ports.get(d.B);
    if (!d.settles) d.pumper = setInterval(() => { if (!d.net.gate) d.net.pump(); }, 1);
    if (stateA) await d.A.load(stateA);
    if (stateB) await d.B.load(stateB);
    if (checkpoints && scripts.includes(LUA_MAIN)) await Promise.all([checkpointsOn(d.A, { keep: checkpoints === 'keep' }), checkpointsOn(d.B, { keep: checkpoints === 'keep' })]);
    // The game's default `dialogue` is "both". The bench keeps the old "either" in every scenario
    // that does not say otherwise, so the many that press A once in a shared scene stay as they were; dialogue-modes tests the default itself
    // (COOP_BENCH_DIALOGUE=default leaves the game's own) and the ones that need "both" set it themselves
    if (scripts.includes(LUA_MAIN) && process.env.COOP_BENCH_DIALOGUE !== 'default') await Promise.all([d.A, d.B].map((e) => e.lua('coop.client:set_rule("dialogue", "either")')));
    if (scripts.includes(LUA_MAIN) && !apart) await Promise.all([d.A, d.B].map((e) => e.lua('require("lib.partner").APART = false; return "ok"')));
    await d.step(30);
    return d;
  }

  // every emulator of the room: A and B, plus C in a trio room
  get all() { return this.C ? [this.A, this.B, this.C] : [this.A, this.B]; }

  constructor(net = NET) { this.serverLog = []; this.cfg = net; this.chunk = chunkFor(net); this.settles = SETTLE; }

  // Advances both emulators n frames at once
  async step(n) {
    for (let left = n; left > 0; left -= this.chunk) {
      const k = Math.min(this.chunk, left);
      if (this.settles) { await this.flush(); this.net.hold(); } // settle lets in what the games wrote during the chunk once both have run it
      await Promise.all(this.all.map((e) => e.runFrames(k)));
      await this.between();
    }
  }

  // With settle: what a game wrote outside a frame (Lua run by the scenario: a host or join, a rule, a request) goes to the network
  // before the next frame. `frames 0` gives the host's byte counts (Emu.dirty: a command that ran Lua since the last count).
  async flush() {
    const dirty = this.all.filter((e) => e.dirty && !e.dead && e.net === this.net);
    if (!dirty.length) return;
    await Promise.all(dirty.map((e) => e.runFrames(0)));
    await this.settle();
  }

  // With settle, frames one emulator runs outside step() (a scenario's press or wait): settled like a chunk of step()
  async solo(e, n) {
    await this.flush();
    this.net.hold();
    const r = await e.runFrames(n);
    await this.between();
    return r;
  }

  // What runs between two chunks (also for a scenario that runs frames itself): settle, the relay delivers everything first (see
  // SETTLE in emu.mjs). Where settle is off, fast (the story sweep's cases, also shared-scene-ghost-behind's; COOP_FAST) only yields to the event loop
  // and the rest sleeps. Settle wins over fast: fast only meant "no timer", and a single turn depends on the clock (story-flags-shared failed once
  // in 68 under load with it; shared-scene-ghost-behind's Steven case at 80/30 hung once in 4 with it)
  async between() {
    this.net.pump();
    await (this.settles ? this.settle() : this.fast || process.env.COOP_FAST ? turn()
      : sleep(SLEEP_MS ?? (this.oldHost ? OLD_LINUX_SLEEP : this.cfg ? 1 : 4)));
  }

  // Drains the relay in this process until nothing moves: every message a game sent is in the other game's socket (or held by
  // the simulated network for a later frame). It counts bytes and turns of the event loop, never milliseconds. First every byte
  // the chunk wrote is in (the gate closed), then release() lets it in (A's first) and the relay's answers go round until none is left.
  async settle() {
    await this.drain();
    for (let r = 0; r < SETTLE_MAX && (this.net.gate || this.net.pending()); r++) { this.net.release(); await this.drain(); }
  }

  async drain() {
    let idle = 0;
    for (let i = 0; i < SETTLE_MAX && idle < SETTLE_IDLE; i++) {
      const before = this.net.activity;
      this.net.pump();
      await turn();
      idle = this.net.activity === before && !this.net.busy() ? idle + 1 : 0;
    }
    if (idle < SETTLE_IDLE && !this.warnedSettle) { this.warnedSettle = true; console.log(`  note: the relay did not go idle in ${SETTLE_MAX} turns (Duo.settle)`); }
  }

  // `who` walks `tiles` tiles while both emulators advance; returns its final position
  async walk(who, dir, tiles = 1) {
    await who.keys(KEY[dir]);
    await this.step(holdFrames(tiles));
    await who.keys(0);
    await this.step(12);
    return pos(who);
  }

  // Advances until pred() is true (or max frames). Returns frames used or -1.
  async until(pred, { max = 600 } = {}) {
    for (let used = 0; used <= max; used += this.chunk) {
      if (await pred()) return used;
      await this.step(this.chunk);
    }
    return -1;
  }

  // A creates the room and B joins. Returns the code.
  async connect() {
    await this.A.lua(`coop.host("127.0.0.1", ${this.ports.get(this.A)})`);
    const code = (await this.until(async () => (await this.A.lua('return tostring(coop.client.room)')) !== 'nil', { max: 300 })) >= 0
      ? await this.A.lua('return tostring(coop.client.room)') : null;
    if (!code) throw new Error('A does not get a room code');
    await this.B.lua(`coop.join("${code}", "127.0.0.1", ${this.ports.get(this.B)})`);
    const ok = await this.until(async () =>
      (await this.A.lua('return tostring(coop.client.partner_present)')) === 'true' &&
      (await this.B.lua('return tostring(coop.client.partner_present)')) === 'true', { max: 600 });
    if (ok < 0) throw new Error('the two clients do not see each other in the room');
    // COOP_BENCH_LEASH=n: any scenario with the leash on (leash_tiles = n, the host's rule, in force in both)
    const n = Number(process.env.COOP_BENCH_LEASH ?? 0);
    if (n > 0) {
      await this.A.lua(`coop.client:set_rule("leash_tiles", ${n})`);
      if ((await this.until(async () => (await this.B.lua('return tostring(coop.client:_rules().leash_tiles)')) === String(n), { max: 300 })) < 0) {
        throw new Error(`COOP_BENCH_LEASH: leash_tiles = ${n} does not reach B`);
      }
    }
    return code;
  }

  async close() {
    if (this.pumper) clearInterval(this.pumper);
    if (this.cfg && !this.quiet) console.log(`  (${this.net.summary()})`);
    this.net.close();
    if (this.tls && !this.quiet) console.log(`  (${this.tls.summary()})`);
    this.tls?.close();
    await Promise.allSettled(this.all.map((e) => e.close()));
    this.srv?.server.close();
    this.srv?.server.closeAllConnections?.();
  }
}

// State of both games on one line (for the detail of a failing check). A name the record lacks reads -1 (an expansion build has
// no gActiveBattler in rebuilt games); its battler buffer A sits in the heap block gBattleResources points to, at the
// record's BRES_BUFFER_A (the diagnosis must describe the state, not throw, on a build without gActiveBattler).
Duo.prototype.diag = async function () {
  const one = (e) => {
    const at = e.syms?.sym ?? sym;
    const has = (n) => { try { at(n); return true; } catch { return false; } };
    const r8 = (n, o = 0) => (has(n) ? `emu:read8(${at(n) + o})` : '-1');
    const bufA2 = (o) => (K.BRES_BUFFER_A === undefined ? r8('gBattleBufferA', 0x400 + o)
      : `(emu:read32(${at('gBattleResources')}) ~= 0 and emu:read8(emu:read32(${at('gBattleResources')}) + ${K.BRES_BUFFER_A + 0x400 + o}) or -1)`);
    return e.lua(`local c = coop.client; local b = c.box; local p = c.pair
    return string.format("%s: pair %s, cb2 %08x, main %08x, vl act %d sent %d recv %d ovfl %d in %d/%d out %d/%d, inbox %d, room %s/%s, block %d script %d, exec %08x comm %02x%02x%02x%02x, active %d funcs %08x %08x %08x %08x, bufA2 %02x%02x",
      "${e.name}", tostring(p.state), emu:read32(${at('gMain') + 4}), emu:read32(${at('gBattleMainFunc')}), b:u8("VL_ACTIVE"), b:u32("VL_SENT"), b:u32("VL_RECV"),
      b:u8("VL_OVERFLOW"), b:u8("VL_IN_HEAD"), b:u8("VL_IN_TAIL"), b:u8("VL_OUT_HEAD"), b:u8("VL_OUT_TAIL"), #p.inbox,
      tostring(c.in_room), tostring(c.partner_present), emu:read8(${at('sLockFieldControls')}), emu:read8(${at('sGlobalScriptContextStatus')}), emu:read32(${at('gBattleControllerExecFlags')}), emu:read8(${at('gBattleCommunication')}), emu:read8(${at('gBattleCommunication') + 1}), emu:read8(${at('gBattleCommunication') + 2}), emu:read8(${at('gBattleCommunication') + 3}), ${r8('gActiveBattler')}, emu:read32(${at('gBattlerControllerFuncs')}), emu:read32(${at('gBattlerControllerFuncs') + 4}), emu:read32(${at('gBattlerControllerFuncs') + 8}), emu:read32(${at('gBattlerControllerFuncs') + 12}), ${bufA2(0)}, ${bufA2(1)})`).catch((x) => `${e.name}: ${x.message}`);
  };
  return `${await one(this.A)} | ${await one(this.B)}`;
};
