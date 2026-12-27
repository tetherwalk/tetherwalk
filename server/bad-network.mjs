// SPDX-License-Identifier: GPL-3.0-or-later

// Test helper: a bad connection between a player and the relay, and a player that behaves like the game's client about deliveries.
// createBadNetwork: a TCP proxy (latency, jitter, bandwidth cap, stalls, resets, half-open connections, lines split at any byte).
// createBadUdp: the same for the voice packets (loss, duplicates, reordering, delay).
// The same seed gives the same decisions; how the operating system slices and schedules the bytes still varies.
// Used by bad-network.test.mjs and long-run.mjs. Only the standard library.
import net from 'node:net';
import dgram from 'node:dgram';
import { randomBytes } from 'node:crypto';

export const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

/** A small seeded generator (mulberry32): returns numbers in [0, 1). */
export function random(seed) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6D2B79F5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

const between = (rnd, [lo, hi]) => lo + rnd() * (hi - lo);
const HIGH_WATER = 64 * 1024; // past this the proxy stops reading, so the sender feels a slow line

/** One direction of one link: what arrives from `src` reaches `dst` later, in the same order. */
function pipe(link, src, dst, profile, rnd, count) {
  const queue = [];
  let timer = null;
  let last = 0; // when the last queued piece is due: nothing may overtake it
  let queued = 0;
  let stallUntil = 0;
  let nextStall = 0;
  let paused = false;
  let first = true;
  let trap = null;

  const arm = () => {
    if (timer || !queue.length || link.dead) return;
    timer = setTimeout(flush, Math.max(0, queue[0].due - Date.now()));
  };
  function flush() {
    timer = null;
    if (link.dead) return;
    const now = Date.now();
    while (queue.length && queue[0].due <= now) {
      const { bytes, end, cut } = queue.shift();
      if (end) { dst.end(); continue; }
      queued -= bytes.length;
      if (cut) { dst.write(bytes, () => setTimeout(() => link.cut(), 5)); queue.length = 0; return; }
      dst.write(bytes);
      if (profile.split) break; // one piece per turn, so that the pieces arrive apart
    }
    if (queued < HIGH_WATER && !paused) src.resume();
    if (profile.split && queue.length) timer = setTimeout(flush, Math.max(1, queue[0].due - Date.now()));
    else arm();
  }
  function push(bytes, extra) {
    const now = Date.now();
    let due = now + (profile.latencyMs ?? 0) + (profile.jitterMs ? rnd() * profile.jitterMs : 0);
    // the connection's own handshake costs a round trip before the first byte
    if (first && profile.handshake) due += 2 * (profile.latencyMs ?? 0);
    first = false;
    if (profile.stalls) {
      if (!nextStall) nextStall = now + between(rnd, profile.stalls.every);
      if (now >= nextStall) { stallUntil = now + between(rnd, profile.stalls.for); nextStall = stallUntil + between(rnd, profile.stalls.every); }
    }
    due = Math.max(due, stallUntil, last);
    if (profile.bytesPerS) due += bytes.length * 1000 / profile.bytesPerS;
    last = due;
    queue.push({ due, bytes, ...extra });
    queued += bytes.length;
  }

  src.on('data', (chunk) => {
    if (link.dead) return; // half-open: read and thrown away
    count.bytes += chunk.length;
    count.pieces += 1;
    if (trap) {
      const at = chunk.indexOf(trap);
      if (at >= 0) { // forwarded up to the middle of the matching text, then both ends are reset
        trap = null;
        push(chunk.subarray(0, at + 3), { cut: true });
        return arm();
      }
    }
    if (!profile.split) push(chunk);
    else {
      for (let from = 0; from < chunk.length;) {
        const n = 1 + Math.floor(rnd() * profile.split);
        push(chunk.subarray(from, from + n));
        from += n;
      }
    }
    if (queued >= HIGH_WATER) src.pause();
    arm();
  });
  src.on('close', () => {
    if (link.dead) return;
    push(Buffer.alloc(0), { end: true });
    arm();
  });

  return {
    stall(ms) { stallUntil = Math.max(stallUntil, Date.now() + ms); for (const p of queue) p.due = Math.max(p.due, stallUntil); last = Math.max(last, stallUntil); },
    pause() { paused = true; src.pause(); },
    cutOn(text) { trap = text; },
    clear() { clearTimeout(timer); timer = null; queue.length = 0; },
  };
}

/**
 * Starts a proxy to the relay on a free loopback port.
 * @param {object} opts port and host (the relay's; this device unless said), seed, and the default profile of new links: latencyMs (one way), jitterMs, bytesPerS,
 *   stalls ({every: [ms, ms], for: [ms, ms]}), split (longest piece in bytes), handshake (charge a round trip to a new connection).
 * @returns {Promise<{port: number, links: object[], next: (profile: object) => void, close: () => Promise<void>}>} `next` sets the
 *   profile (and `from`, the loopback address the relay sees) of the connections accepted after it.
 */
export async function createBadNetwork({ port, host = '127.0.0.1', seed = 1, ...profile }) {
  const links = [];
  let current = profile;
  const server = net.createServer((client) => {
    const p = { ...current };
    const up = net.connect({ port, host, ...(p.from ? { localAddress: p.from } : {}) });
    const n = links.length;
    const link = { dead: false, relayClosedAt: 0, up: { bytes: 0, pieces: 0 }, down: { bytes: 0, pieces: 0 } };
    for (const s of [client, up]) { s.setNoDelay(true); s.on('error', () => {}); }
    const toRelay = pipe(link, client, up, p, random(seed * 1000 + n * 2), link.up);
    const toPlayer = pipe(link, up, client, { ...p, handshake: false }, random(seed * 1000 + n * 2 + 1), link.down);
    up.on('close', () => { link.relayClosedAt = Date.now(); });
    /** Both ends get a reset at once: what was still on the way is lost. */
    link.cut = () => {
      link.dead = true;
      toRelay.clear();
      toPlayer.clear();
      for (const s of [client, up]) if (!s.destroyed) s.resetAndDestroy();
    };
    /** Nothing arrives any more, either way, and nobody is told: the proxy keeps both sockets open. */
    link.halfOpen = () => { link.dead = true; toRelay.clear(); toPlayer.clear(); client.resume(); up.resume(); };
    link.stall = (ms) => { toRelay.stall(ms); toPlayer.stall(ms); };
    link.slowReader = () => toPlayer.pause(); // the player stops reading: the relay's buffers fill
    link.cutToPlayer = (text) => toPlayer.cutOn(text);
    link.cutToRelay = (text) => toRelay.cutOn(text);
    link.destroy = () => { link.dead = true; toRelay.clear(); toPlayer.clear(); client.destroy(); up.destroy(); };
    links.push(link);
  });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  return {
    port: server.address().port,
    links,
    next(p) { current = p; },
    close() { for (const l of links) l.destroy(); return new Promise((r) => server.close(r)); },
  };
}

/**
 * A UDP proxy to the voice forwarder. Every datagram, either way, can be lost, sent twice, held back behind later ones or delayed.
 * @param {object} opts port (the forwarder's), seed, loss and dup and reorder (0 to 1), delayMs, jitterMs.
 * @returns {Promise<{port: number, stats: object, close: () => void}>}
 */
export async function createBadUdp({ port, seed = 1, loss = 0, dup = 0, reorder = 0, delayMs = 0, jitterMs = 0 }) {
  const rnd = random(seed);
  const front = dgram.createSocket('udp4');
  const backs = new Map(); // player address -> its own socket to the forwarder, so that the forwarder sees a stable port
  const stats = { up: 0, down: 0, lostUp: 0, lostDown: 0, dupUp: 0, dupDown: 0, held: 0 };
  let closed = false;

  function pass(dir, send) {
    stats[dir ? 'down' : 'up']++;
    if (rnd() < loss) { stats[dir ? 'lostDown' : 'lostUp']++; return; }
    const copies = rnd() < dup ? 2 : 1;
    if (copies === 2) stats[dir ? 'dupDown' : 'dupUp']++;
    let ms = delayMs + rnd() * jitterMs;
    if (rnd() < reorder) { stats.held++; ms += 60; } // three voice frames late
    for (let i = 0; i < copies; i++) setTimeout(() => { if (!closed) send(); }, ms + i * 3);
  }

  front.on('message', (msg, from) => {
    const key = `${from.address}:${from.port}`;
    let back = backs.get(key);
    if (!back) {
      back = dgram.createSocket('udp4');
      backs.set(key, back);
      back.on('message', (m) => pass(1, () => front.send(m, from.port, from.address)));
      back.bind(0, '127.0.0.1');
      back.once('listening', () => pass(0, () => back.send(msg, port, '127.0.0.1')));
      return;
    }
    pass(0, () => back.send(msg, port, '127.0.0.1'));
  });
  await new Promise((r) => front.bind(0, '127.0.0.1', r));
  return {
    port: front.address().port,
    stats,
    close() { closed = true; front.close(); for (const b of backs.values()) b.close(); },
  };
}

/**
 * A player of the relay. About deliveries it does what the game's client does: it keeps the last id applied, ignores any id up to it,
 * says it in `hi` on every join, and confirms with `sd` when the game saves. It names each delivery (`uid`), keeps it until the relay
 * answers `ga`, sends the unanswered ones again after its `hi` and new ones behind them.
 * `accepted` holds the deliveries the relay has answered `ga`.
 */
export class Player {
  constructor(name) {
    this.name = name;
    this.sock = null;
    this.last = 0; // highest delivery id applied
    this.save = 0;
    this.seq = 0;
    this.sent = []; // numbers of the deliveries sent, in order
    this.accepted = new Set();
    this.applied = []; // numbers of the partner's deliveries applied, in order
    this.overtaken = []; // deliveries thrown away because a higher id had arrived first: lost for this game
    this.log = []; // every message received, with its time
    this.unanswered = new Map(); // uid -> { i: number, line } in the order given
    this.ready = false; // in a room and its `hi` sent: what is given goes out at once
    this.waiting = new Set();
    this.k = undefined;
    this.room = undefined;
    this.seat = undefined;
  }

  connect(port) {
    this.drop();
    const sock = net.connect(port, '127.0.0.1');
    this.sock = sock;
    let rest = ''; // half a line of an old connection is never glued to the new one
    sock.setEncoding('utf8');
    sock.setNoDelay(true);
    sock.on('error', () => {});
    sock.on('close', () => { if (this.sock === sock) { this.sock = null; this.ready = false; this.note({ t: 'closed' }); } });
    sock.on('data', (d) => {
      if (this.sock !== sock) return;
      const lines = (rest + d).split('\n');
      rest = lines.pop();
      for (const line of lines) this.receive(JSON.parse(line));
    });
  }

  note(m) {
    m.at = Date.now();
    this.log.push(m);
    for (const w of this.waiting) if (w.test(m)) { this.waiting.delete(w); w.ok(m); }
  }

  receive(m) {
    if (m.t === 'joined') {
      this.room = m.room;
      this.seat = m.seat ?? (m.host ? 0 : 1);
      if (m.vk) this.k = m.vk;
      this.say({ t: 'hi', n: this.save, q: this.last });
      for (const d of this.unanswered.values()) this.say(d.line);
      this.ready = true;
    } else if (m.t === 'gf') {
      if (m.id > this.last) { this.last = m.id; this.applied.push(m.i); }
      else if (!this.applied.includes(m.i)) this.overtaken.push(m.i);
    } else if (m.t === 'ga' && this.unanswered.has(m.uid)) {
      this.accepted.add(this.unanswered.get(m.uid).i);
      this.unanswered.delete(m.uid);
    }
    this.note(m);
  }

  say(m) { if (this.sock && !this.sock.destroyed) this.sock.write(`${JSON.stringify(m)}\n`); }

  /** Resolves with the next message that passes `test`. */
  next(test, ms = 10_000, what = 'a message') {
    return new Promise((ok, no) => {
      const w = { test, ok: (m) => { clearTimeout(t); ok(m); } };
      const t = setTimeout(() => { this.waiting.delete(w); no(new Error(`${this.name}: no ${what} in ${ms} ms; last: ${JSON.stringify(this.log.slice(-4))}`)); }, ms);
      this.waiting.add(w);
    });
  }

  async enter(port, msg) {
    const answer = this.next((m) => m.t === 'joined' || m.t === 'error' || m.t === 'closed', 15_000, 'answer to the join');
    this.connect(port);
    this.say({ v: 4, ga: true, ...msg });
    return answer;
  }

  create(port) { return this.enter(port, { t: 'create' }); }

  join(port, room, more = {}) { return this.enter(port, { t: 'join', room, ...more }); }

  /** Back to its own seat of its own room with the seat's secret, on a new connection. Resolves with the time it took, in ms. */
  async comeBack(port) {
    const t0 = Date.now();
    for (;;) {
      const m = await this.enter(port, { t: 'join', room: this.room, seat: this.seat, k: this.k });
      if (m.t === 'joined') return Date.now() - t0;
      if (Date.now() - t0 > 15_000) throw new Error(`${this.name}: not back in the room: ${JSON.stringify(m)}`);
      await wait(250);
    }
  }

  give(count = 1) {
    for (let i = 0; i < count; i++) {
      this.sent.push(++this.seq);
      const line = { t: 'gf', k: 1, i: this.seq, n: 1, b: this.save, uid: randomBytes(8).toString('hex') };
      this.unanswered.set(line.uid, { i: this.seq, line });
      if (this.ready) this.say(line);
    }
  }

  /** A joint save: what was applied is now in the game, the relay may forget it. */
  confirm() { this.say({ t: 'sd', n: ++this.save, q: this.last }); }

  drop() {
    const s = this.sock;
    this.sock = null;
    this.ready = false;
    s?.destroy();
  }
}
