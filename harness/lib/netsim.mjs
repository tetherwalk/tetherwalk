// SPDX-License-Identifier: GPL-3.0-or-later

// Simulated network between each emulator and the room server: a TCP proxy that holds data for a time measured in
// frames of the emulator itself (60 per second), with delay, variation (jitter) and stalls followed by a burst.
// Like TCP, it never reorders or loses: each chunk leaves when its turn comes and never before the previous one.
//   COOP_NET="150"        150 ms one way between the two players (75 ms per leg: client→server and server→client)
//   COOP_NET="150/60"     and also up to 60 ms of variation (up to 30 per leg, random on each chunk)
//   COOP_NET_STALL="20/400"  on average a 400 ms stall every 20 s on each leg (the default with COOP_NET; "0" removes it)
//   COOP_NET_SEED=n       random seed (default 1): the same seed repeats the same network
import net from 'node:net';
import { tap as recordTap, recordPath } from './record-bc.mjs';

const FPS = 60;
const ms2f = (ms) => ms * FPS / 1000;

export function netConfig(env = process.env) {
  if (!env.COOP_NET) return null;
  const [delay, jitter = 0] = env.COOP_NET.split('/').map(Number);
  const [every, stallMs] = (env.COOP_NET_STALL ?? '20/400').split('/').map(Number);
  return { delay, jitter, stallEvery: every || 0, stallMs: stallMs || 0, seed: Number(env.COOP_NET_SEED ?? 1) };
}

// Small deterministic pseudo-random generator (mulberry32)
function rng(seed) {
  let a = seed >>> 0;
  return () => { a = (a + 0x6D2B79F5) >>> 0; let t = a; t = Math.imul(t ^ (t >>> 15), t | 1); t ^= t + Math.imul(t ^ (t >>> 7), t | 61); return ((t ^ (t >>> 14)) >>> 0) / 4294967296; };
}

// One direction of a connection: queue of chunks with the frame at which they leave
class Leg {
  constructor(cfg, rand, clock, out) {
    Object.assign(this, { cfg, rand, clock, out, q: [], last: 0, stallUntil: -1, lastClock: clock() });
    this.stats = { chunks: 0, maxHold: 0, stalls: 0 };
  }
  push(data, now = this.clock()) {
    if (this.trap && this.trap(data)) { this.trap = null; this.held = true; } // this chunk and everything after it is held, nothing before it
    if (this.cfg.delay === 0 && this.cfg.jitter === 0 && this.q.length === 0 && !this.held && now >= this.stallUntil) { this.out(data); return; }   // no simulated network: direct
    const hold = ms2f(this.cfg.delay / 2 + this.rand() * this.cfg.jitter / 2);
    this.last = Math.max(this.last, now + hold, this.stallUntil);
    this.q.push({ at: this.held ? Infinity : this.last, data, t0: now });
  }
  pump() {
    const now = this.clock();
    // stalls: drawn per elapsed frame
    const { stallEvery, stallMs } = this.cfg;
    if (stallEvery > 0 && now > this.lastClock) {
      const p = 1 - Math.pow(1 - 1 / (stallEvery * FPS), now - this.lastClock);
      if (now >= this.stallUntil && this.rand() < p) { this.stallUntil = now + ms2f(stallMs); this.stats.stalls++; }
    }
    this.lastClock = now;
    let n = 0;
    while (n < this.q.length && this.q[n].at <= now && now >= this.stallUntil) n++;
    if (n === 0) return;
    const out = this.q.splice(0, n);
    for (const c of out) this.stats.maxHold = Math.max(this.stats.maxHold, now - c.t0);
    this.stats.chunks += n;
    this.out(Buffer.concat(out.map((c) => c.data)));   // what was held arrives all at once, as after a real stall
  }
}

export class NetSim {
  // cfg null = no delay (direct pass), but it still serves to cut or silence a player
  constructor(cfg, targetPort, targetHost = '127.0.0.1') {
    this.cfg = cfg ?? { delay: 0, jitter: 0, stallEvery: 0, stallMs: 0, seed: 1 };
    this.target = targetPort; this.targetHost = targetHost; this.legs = []; this.servers = []; this.socks = []; this.rand = rng(this.cfg.seed);
    this.byEmu = new Map();
    // activity: bumped by every socket event and every delivery of this network, so Duo.settle can tell when the relay went quiet
    this.activity = 0;
    // The gate (Duo.step with settle): while both games run a chunk, what reaches the network is held per emulator and
    // let in after the chunk, the first emulator's (A) before the second's. Without it a message one game wrote mid-chunk reached
    // the other mid-chunk or not, and the relay saw two games' messages in either order, depending on which emulator the machine
    // ran faster.
    // `queue`: the gate never opens by itself; every socket event waits for release(), which
    // only Duo.settle calls, so the network moves at the same points of the frame clock on every run. release() lets in one
    // piece per leg (every byte it got since the last release), stamped with the frame its game was at on that last release
    // (for a chunk: the frame the chunk began at). The number of pushes, and so the draws of the shared random generator, no
    // longer depends on how the kernel and Node cut a game's writes into `data` events.
    this.emus = []; this.gate = false; this.queue = false; this.held = new Map(); this.relFrame = new Map();
    // Byte accounting: the proxy's game-side sockets by the game's port, the relay's sockets by the proxy's port, and
    // what each game's host says its sockets wrote (Emu.frames). Duo.settle waits until every byte written is read on the other end.
    this.gameSock = new Map(); this.relaySock = new Map(); this.wrote = new Map();
  }

  hold() { this.gate = true; }
  // Lets in what the gate held: per emulator in portFor order, per leg in the order the legs were made (the game's way up
  // first), all the leg's bytes in one push, then the other events (end, close, error) in the order they came
  release() {
    this.gate = false;
    for (const e of this.emus) {
      const q = this.held.get(e);
      const f = this.relFrame.get(e) ?? e.frame;
      this.relFrame.set(e, e.frame);
      if (!q) continue;
      this.held.delete(e);
      for (const l of this.byEmu.get(e)?.legs ?? []) {
        const parts = q.data.get(l);
        if (parts) this.record(e, l, parts);
        if (parts) l.push(parts.length === 1 ? parts[0] : Buffer.concat(parts), f);
      }
      for (const fn of q.fns) fn(f);
    }
  }
  // something waits for release()
  pending() { return this.held.size > 0; }
  _q(emu) { let q = this.held.get(emu); if (!q) this.held.set(emu, q = { data: new Map(), fns: [] }); return q; }
  // bytes for a leg: in now, or at the next release() while the gate is closed (always with `queue`)
  data(emu, leg, d) {
    if (!this.gate && !this.queue) { this.record(emu, leg, [d]); leg.push(d, emu.frame); return; }
    const m = this._q(emu).data;
    (m.get(leg) ?? m.set(leg, []).get(leg)).push(d);
  }
  // COOP_RECORD_BC (record-bc.mjs): what a game writes towards the relay, by the game's seat; off, it does nothing
  record(emu, leg, parts) {
    if (leg.dir !== 'up' || !recordPath()) return;
    recordTap(this.emus.indexOf(emu), leg, Buffer.concat(parts));
  }
  // fn(frame) now, or at the next release()
  later(emu, fn) {
    if (!this.gate && !this.queue) { fn(emu.frame); return; }
    this._q(emu).fns.push(fn);
  }

  // The relay in this process (Duo.start): its sockets by the port of the proxy socket on their other end
  relay(server) { server.on('connection', (s) => { this.relaySock.set(s.remotePort, s); }); }
  // What `frames` said about an emulator's sockets (Emu.frames): " port:bytes" for each socket that wrote anything, all of it
  setWrote(emu, reply) {
    const m = new Map();
    for (const [, port, n] of reply.matchAll(/ (\d+):(\d+)/g)) m.set(Number(port), Number(n));
    this.wrote.set(emu, m);
  }
  // What `frames` waits for before it runs: " port:bytes" per live game-side socket of `emu` (every byte the proxy wrote to it)
  needs(emu) {
    let s = '';
    for (const c of this.byEmu.get(emu)?.socks ?? []) if (c._game && !c.destroyed) s += ` ${c._port}:${c.bytesWritten}`;
    return s;
  }
  // Every byte one end wrote has been read at the other: each game's (its host's count) at the proxy, and both ways between the
  // proxy and the relay. A loaded kernel can hand bytes over late, and no number of quiet event-loop turns proves they are in.
  balanced() {
    for (const [e, m] of this.wrote) {
      if (e.dead) continue;
      for (const [port, n] of m) {
        const c = this.gameSock.get(port);
        if (!c) return false; // a connection the proxy has not accepted yet
        if (!c.destroyed && c.bytesRead < n) return false;
      }
    }
    if (this.relaySock.size === 0) return true; // no relay in this process to count against (a test's own server)
    for (const up of this.socks) {
      if (up._game || up.destroyed || up.connecting) continue;
      const r = this.relaySock.get(up.localPort);
      if (!r) return false; // the relay has not accepted it yet
      if (r.destroyed) continue;
      if (r.bytesRead < up.bytesWritten || up.bytesRead < r.bytesWritten) return false;
    }
    return true;
  }

  // Something is still on its way that no event has reported yet: a leg holds a chunk it may deliver now, a connection to the relay
  // is being made, a socket still has bytes Node did not hand to the kernel, or bytes one end wrote the other has not read
  // (Duo.settle waits for none of these)
  busy() {
    for (const s of this.socks) if (s.connecting || (s.writableLength > 0 && !s.destroyed)) return true;
    for (const l of this.legs) if (l.q.length > 0 && l.q[0].at <= l.clock() && l.clock() >= l.stallUntil) return true;
    return !this.balanced();
  }

  // A port of its own per emulator, to measure each leg with its emulator's clock
  async portFor(emu) {
    this.emus.push(emu);
    this.relFrame.set(emu, emu.frame);
    if (this.queue) emu.net = this; // Emu.frames: the byte counts, and a frame run outside Duo.step settles (Duo.solo)
    const srv = net.createServer((c) => {
      this.activity++;
      // refused, but known: what the game wrote to it is not waited for (balanced(); every settle ran to its limit until up())
      if (this.downs?.has(emu)) { this.gameSock.set(c.remotePort, c); c.destroy(); return; }
      const up = net.connect(this.target, this.targetHost);
      c.setNoDelay(true); up.setNoDelay(true); // like the server: no Nagle, each chunk leaves as soon as its turn comes
      const clock = () => emu.frame;
      const a = new Leg(this.cfg, this.rand, clock, (b) => { this.activity++; if (!up.destroyed) up.write(b); });
      const b = new Leg(this.cfg, this.rand, clock, (d) => { this.activity++; if (!c.destroyed) c.write(d); });
      // every event of either socket counts as activity (Duo.settle)
      const tick = () => { this.activity++; };
      for (const s of [c, up]) for (const ev of ['data', 'connect', 'end', 'close', 'error']) s.on(ev, tick);
      a.dir = 'up'; b.dir = 'down';
      this.legs.push(a, b);
      this.socks.push(c, up);
      c._game = true; c._port = c.remotePort; this.gameSock.set(c._port, c);
      const mine = this.byEmu.get(emu) ?? { legs: [], socks: [] };
      mine.legs.push(a, b); mine.socks.push(c, up); this.byEmu.set(emu, mine);
      c.on('data', (d) => this.data(emu, a, d));
      up.on('data', (d) => this.data(emu, b, d));
      // a close also travels with delay: it leaves once what came before has been delivered
      const close = (leg, s) => (f) => { leg.push(Buffer.alloc(0), f); leg.closing = s; };
      c.on('end', () => this.later(emu, close(a, up))); up.on('end', () => this.later(emu, close(b, c)));
      // The game's side: when the game closes its socket (coop.leave: send, then close) the OS may report a reset instead of an
      // orderly end, depending on what was still unread (a Windows race). What the game sent before closing is already in flight and
      // still arrives, so any close of the game's side but cut() travels like an orderly one (the drop-while-walking scenario lost its "leave" this way).
      const gameClosed = () => { if (c._orphan) return; if (c._cut) up.destroy(); else this.later(emu, (f) => { if (!a.closing) close(a, up)(f); }); };
      c.on('error', gameClosed); up.on('error', () => this.later(emu, () => c.destroy()));
      // an orderly close (end) waits for what came before it, like TCP; only an abrupt one (cut) cuts the other side at once
      c.on('close', gameClosed); up.on('close', () => this.later(emu, () => { if (!b.closing) c.destroy(); }));
    });
    await new Promise((res) => srv.listen(0, '127.0.0.1', res));
    this.servers.push(srv);
    return srv.address().port;
  }

  // legs by emulator in portFor order (A, then B), not in the order their connections happened to arrive: each pump may draw
  // a stall from the shared generator, so the order of the draws stays the same from run to run
  pump() {
    for (const l of this.emus.flatMap((e) => this.byEmu.get(e)?.legs ?? [])) {
      l.pump();
      if (l.closing && l.q.length === 0) { l.closing.end(); l.closing = null; }
    }
  }

  // Cuts an emulator's connections at once (the game closes or crashes): the server notices and tells the other one
  // The emulator's network goes away: its connections are cut and every new one is refused until up()
  down(emu) { (this.downs ??= new Set()).add(emu); this.cut(emu); }
  up(emu) { this.downs?.delete(emu); }
  // The emulator's own socket fails while the relay's end stays open and is told nothing (a connection left half open by a change of
  // network): used after blackhole(emu), so what either end had on its way is lost
  orphan(emu) { for (const s of this.byEmu.get(emu)?.socks ?? []) if (s._game && !s.destroyed) { s._orphan = true; s.destroy(); } }
  cut(emu) { for (const s of this.byEmu.get(emu)?.socks ?? []) { s._cut = true; s.destroy(); } }
  // The server closes an emulator's connections the orderly way (a FIN, as a relay that is stopped or restarted does; NET1): the game
  // reads end of stream, not a reset. What was already sent to the game still arrives first.
  fin(emu) { for (const s of this.byEmu.get(emu)?.socks ?? []) if (s._game && !s.destroyed) s.end(); }
  // Silences an emulator without closing anything (loses coverage): nobody is told, nothing simply arrives any more.
  // dir: only one direction ('up': what that emulator sends; 'down': what reaches it); without dir, both.
  blackhole(emu, dir) { for (const l of this.byEmu.get(emu)?.legs ?? []) if (!dir || l.dir === dir) l.stallUntil = Infinity; }
  // A long stall that loses nothing (a tunnel, a lift): this emulator's traffic waits `frames` of its own, then arrives all at once
  stall(emu, frames) { for (const l of this.byEmu.get(emu)?.legs ?? []) l.stallUntil = emu.frame + frames; }
  // Like blackhole, but from the first chunk that matches `re` (that chunk included), to lose one exact message. Returns
  // { hit } (hit turns true when it happens).
  trap(emu, dir, re) {
    const h = { hit: false };
    for (const l of this.byEmu.get(emu)?.legs ?? []) if (l.dir === dir) l.trap = (d) => re.test(d.toString('latin1')) && (h.hit = true);
    return h;
  }
  // Coverage returns: what was held leaves at once, in order, and the network goes on as before
  heal(emu, dir) {
    for (const l of (this.byEmu.get(emu)?.legs ?? []).filter((x) => !dir || x.dir === dir)) {
      const now = l.clock();
      l.stallUntil = -1; l.held = false; l.last = now;
      for (const c of l.q) c.at = Math.min(c.at, now);
    }
  }

  summary() {
    const s = this.legs.reduce((acc, l) => ({ chunks: acc.chunks + l.stats.chunks, stalls: acc.stalls + l.stats.stalls, maxHold: Math.max(acc.maxHold, l.stats.maxHold) }), { chunks: 0, stalls: 0, maxHold: 0 });
    return `simulated network ${this.cfg.delay} ms${this.cfg.jitter ? ` ±${this.cfg.jitter}` : ''}, stalls ${this.cfg.stallEvery ? `${this.cfg.stallMs} ms every ~${this.cfg.stallEvery} s` : 'none'}: ${s.chunks} chunks, ${s.stalls} stalls, max held ${(s.maxHold * 1000 / FPS).toFixed(0)} ms per leg`;
  }

  close() { for (const s of this.socks) s.destroy(); for (const s of this.servers) s.close(); }
}
