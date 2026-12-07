// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * Room relay for the co-op mod. Uses only Node's standard library (net).
 *
 * Protocol: docs/protocol.md (one JSON message per line; two seats per room, seat 0 is the host;
 * a trio room, `create {n:3}`, has three). The relay forwards game messages without reading them,
 * except the few it needs for delivery bookkeeping (`gf`, `hi`, `sd`) and the viewer channel (`view`, `fr`).
 * Used by index.mjs (the executable) and by the tests.
 */
import net from 'node:net';
import { randomInt } from 'node:crypto';

export const MAX_LINE = 65536; // longest accepted line, in characters
export const IDLE_MS = 120_000; // a connection that sends nothing for this long is closed
export const MAX_ROOMS = 1000; // rooms held at once
export const ROOM_TTL_MS = 24 * 3600_000; // how long a room with no connected seat is kept for its players to come back
const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // no 0/O or 1/I

export const FRAME_MS = 66; // the viewer channel: at most about 15 frames a second from one publisher
export const MAX_FRAME = 48 * 1024; // and 48 KB a frame (the encoded line)

// Public-server limits; each one can be set by an environment variable in index.mjs (see server/README.md).
// 0 turns a limit off. A loopback address (127.x, ::1) is exempt from the per-address limits unless exemptLoopback is false.
export const LIMITS = {
  maxRoomsPerIp: 5, // rooms one address may hold at once (a room counts for the address that created it)
  maxConnsPerIp: 30, // connections one address may hold at once (two players of a room behind one router, their viewers and phones fit)
  maxMsgPerSec: 400, // messages a connection may send a second, sustained (a burst of twice that is allowed): the game sends a few small lines per frame
  roomIdleMs: 30 * 60_000, // a room whose seats are all connected but where no game message has gone for this long is closed (pings do not count)
  badJoinsMax: 8, // wrong room codes one address may try ...
  badJoinsWindowMs: 60_000, // ... in this window; past it every join from that address is refused for the same time
  badMessagesMax: 20, // consecutive malformed lines before the connection is dropped
  // Memory bounds. An honest room sends 0.2-1 KB/s of game lines and a `gf` delivery is a few dozen bytes; a joint save (`sd`)
  // clears the queue every few minutes. So the caps sit orders of magnitude above honest use and only a client that never acks reaches them.
  maxQueueItems: 2000, // unconfirmed `gf` deliveries kept for one seat (about 30 minutes at one a second, with no save)
  maxQueueBytes: 1024 * 1024, // and their total size (a delivery line is at most maxLine, so this holds at least 16 of the largest)
  maxBacklogBytes: 4 * 1024 * 1024, // bytes written to one socket and not yet taken by its peer: past it the slow socket is closed (the seat is kept, the deliveries wait)
  statsMs: 60_000, // one counters line a minute through `log` (0 turns it off)
};

/**
 * Creates the relay. Nothing listens until the caller runs `server.listen(...)`.
 * @param {object} [opts]
 * @param {(line: string) => void} [opts.log] receives one line per event (never an address or a room code in the stats line).
 * @param {number} [opts.maxRooms] rooms held at once.
 * @param {number} [opts.idleMs] socket inactivity timeout.
 * @param {number} [opts.maxLine] longest accepted line.
 * @param {number} [opts.roomTtlMs] how long a room with no connected seat is kept.
 * @param {number} [opts.frameMs] minimum gap between two viewer frames from one publisher.
 * @param {object|null} [opts.voice] the optional UDP voice forwarder (voice.mjs); the relay only hands it `voice` messages and the seats that leave.
 * @param {boolean} [opts.exemptLoopback] exempt loopback addresses from the per-address limits.
 * Any key of LIMITS can also be passed to override it (0 turns a limit off).
 * @returns {{server: import('node:net').Server, rooms: Map, stats: object, report: () => void}}
 */
export function createServer({ log = () => {}, maxRooms = MAX_ROOMS, idleMs = IDLE_MS, maxLine = MAX_LINE, roomTtlMs = ROOM_TTL_MS, frameMs = FRAME_MS, voice = null, exemptLoopback = true, ...limitOpts } = {}) {
  const L = { ...LIMITS, ...Object.fromEntries(Object.entries(limitOpts).filter(([, v]) => v !== undefined)) };
  const conns = new Map(); // address -> open connections
  const guesses = new Map(); // address -> { n: wrong codes in the window, since, until: refused until }
  const addrOf = (sock) => String(sock.remoteAddress ?? '').replace(/^::ffff:/, '');
  const exempt = (ip) => exemptLoopback && (ip.startsWith('127.') || ip === '::1' || ip === '');
  // code -> { n: 2|3, seats: [socket|null, socket|null(, socket|null)] (seat 0 is the host), saved: the last joint save of each seat,
  //           q: the deliveries waiting for each seat, next: their last id, empty: when it was left empty,
  //           views: the viewer connections of the room (they hold no seat), ip: the address that created it, active: the last game message }
  const rooms = new Map();
  // Counters for the one-line-a-minute report: no address and no room code in them. The drop counts are totals since the start.
  const sizes = new WeakMap(); // queued delivery -> its line size
  const stats = { bytesIn: 0, bytesOut: 0, queueDrops: 0, backlogDrops: 0, rateDrops: 0, otherRefusals: 0 };

  // A socket whose peer does not read: past maxBacklogBytes it is closed with a logged reason, never grown without bound.
  // Its seat is kept like any dropped connection (the deliveries wait for its return), so an honest slow phone only reconnects.
  const send = (sock, msg) => {
    if (!sock || sock.destroyed) return;
    if (L.maxBacklogBytes && sock.writableLength > L.maxBacklogBytes) {
      stats.backlogDrops++;
      log(`connection closed: ${sock.writableLength} bytes waiting for a peer that does not read`);
      sock.destroy();
      return;
    }
    const line = JSON.stringify(msg) + '\n';
    stats.bytesOut += line.length;
    sock.write(line);
  };
  const fail = (sock, code, msg) => send(sock, { t: 'error', code, msg });
  const int = (v) => (Number.isInteger(v) ? v : null);

  const occupied = (r) => r.seats.flatMap((s, i) => (s ? [i] : []));
  // Trio rooms (a mesh): where a game message from `me` goes. echo:true = all three seats (the sender too, in the order the relay took them);
  // to:<seat> = that seat only; otherwise both other seats. A pair room has one other seat.
  const targets = (r, me, msg) => {
    if (r.n === 2) return [1 - me];
    if (msg.echo === true) return [0, 1, 2];
    const to = int(msg.to);
    if (to !== null && to !== me && to >= 0 && to < 3) return [to];
    return [0, 1, 2].filter((i) => i !== me);
  };
  const trioMsg = (r, seat, why, who) => ({ t: 'trio', seats: r.seats.map((s) => !!s), you: seat, why, who });
  // Tell every seat how the room stands (why: joined, left, quit; who: the seat concerned)
  function trioNews(r, why, who) {
    for (const i of occupied(r)) send(r.seats[i], trioMsg(r, i, why, who));
  }

  function newCode() {
    for (;;) {
      let c = '';
      for (let i = 0; i < 4; i++) c += ALPHABET[randomInt(ALPHABET.length)];
      if (!rooms.has(c)) return c;
    }
  }

  // A room whose players dropped is kept (they come back to their seat, the deliveries wait) for roomTtlMs
  function sweep() {
    const now = Date.now();
    for (const [code, r] of rooms) if (r.empty && now - r.empty > roomTtlMs) { rooms.delete(code); log(`room ${code} expired`); }
    for (const [ip, g] of guesses) if (g.until <= now && now - g.since > L.badJoinsWindowMs) guesses.delete(ip);
  }

  // A room whose seats are connected but silent (no game message for roomIdleMs): its players are told and dropped, the room closes
  function sweepIdle() {
    if (!L.roomIdleMs) return;
    const now = Date.now();
    for (const [code, r] of rooms) {
      if (r.empty || now - r.active <= L.roomIdleMs) continue;
      rooms.delete(code);
      log(`room ${code} closed (idle)`);
      for (const s of [...r.seats, ...r.views]) if (s) { s.room = null; voice?.drop(s); fail(s, 'room_idle', 'the room was closed: nobody played in it for a long time'); s.end(); }
    }
  }

  // quit: the player left on purpose ("leave"); otherwise their connection dropped and the seat waits for them
  function leaveRoom(sock, quit) {
    const code = sock.room;
    if (!code) return;
    voice?.drop(sock);
    sock.room = null;
    const r = rooms.get(code);
    if (!r) return;
    r.active = Date.now();
    if (r.n === 3) return leaveTrio(sock, code, r, quit);
    r.seats[sock.seat] = null;
    const other = r.seats[1 - sock.seat];
    if (!other && quit) { rooms.delete(code); log(`room ${code} closed`); return; }
    if (!other) { r.empty = Date.now(); return; }
    send(other, quit ? { t: 'peer_left', quit: true } : { t: 'peer_left' });
    if (!quit) return;
    // the pair is over: what was kept for it goes, and if the host left the one who remains becomes it
    Object.assign(r, { saved: [0, 0], q: [[], []], next: [0, 0] });
    if (sock.seat === 0) {
      r.seats = [other, null];
      other.seat = 0;
      send(other, { t: 'promoted' });
    }
  }

  // A seat that leaves a trio room is freed. Nobody is promoted (seat numbers stay: the game layer decides who plays);
  // both other seats get peer_left and then `trio`. Leaving on purpose forgets what was kept for the seat.
  function leaveTrio(sock, code, r, quit) {
    const seat = sock.seat;
    r.seats[seat] = null;
    r.away[seat] = !quit; // a seat that only dropped stays reserved for its player until they quit or the room closes
    if (!occupied(r).length) {
      if (quit) { rooms.delete(code); log(`room ${code} closed`); } else r.empty = Date.now();
      return;
    }
    if (quit) { r.saved[seat] = 0; r.q[seat] = []; r.next[seat] = 0; }
    for (const i of occupied(r)) send(r.seats[i], quit ? { t: 'peer_left', quit: true, seat } : { t: 'peer_left', seat });
    trioNews(r, quit ? 'quit' : 'left', seat);
  }

  function join(sock, code, r, seat) {
    r.seats[seat] = sock;
    if (r.away) r.away[seat] = false;
    r.empty = null;
    r.active = Date.now();
    sock.room = code;
    sock.seat = seat;
    if (r.n === 3) {
      const others = occupied(r).filter((i) => i !== seat);
      send(sock, { t: 'joined', room: code, host: seat === 0, peer: others.length > 0, saved: Math.min(...occupied(r).map((i) => r.saved[i])), n: 3, seat });
      for (const i of others) send(r.seats[i], { t: 'peer_joined', seat });
      return trioNews(r, 'joined', seat);
    }
    const other = r.seats[1 - seat];
    send(sock, { t: 'joined', room: code, host: seat === 0, peer: !!other, saved: Math.min(...r.saved) });
    if (other) send(other, { t: 'peer_joined' });
  }

  // The viewer channel: `view {room, seat, pub?}` on a connection of its own, which takes no seat. It receives the `fr` frames of
  // `seat`'s screen; with pub:true it is the connection that publishes them (its `fr {w,h,z,d}` goes out with from: seat).
  function startView(sock, msg) {
    if (sock.room || sock.view) return fail(sock, 'already_in_room', 'you are already in a room');
    const r = rooms.get(String(msg.room ?? '').trim().toUpperCase());
    if (!r) return fail(sock, 'no_such_room', 'that room does not exist');
    const seat = int(msg.seat);
    if (seat === null || seat < 0 || seat >= r.n) return fail(sock, 'bad_message', 'seat must be a seat of the room');
    sock.view = { r, seat, pub: msg.pub === true, last: 0, pending: null, timer: null, next: null };
    r.views.add(sock);
    send(sock, { t: 'viewing', room: String(msg.room).trim().toUpperCase(), seat, pub: sock.view.pub });
  }

  function stopView(sock) {
    const v = sock.view;
    if (!v) return;
    sock.view = null;
    v.r.views.delete(sock);
    clearTimeout(v.timer);
  }

  // A reader that is behind gets only the newest frame once it can take more
  function deliver(sock, line) {
    if (sock.destroyed) return;
    if (sock.writableNeedDrain) { sock.view.next = line; return; }
    sock.write(line);
  }

  function publish(sock, msg) {
    const v = sock.view;
    const line = JSON.stringify({ ...msg, from: v.seat }) + '\n';
    if (line.length > MAX_FRAME) return fail(sock, 'frame_too_big', `a frame is at most ${MAX_FRAME} bytes`);
    if (!Number.isInteger(msg.w) || !Number.isInteger(msg.h) || typeof msg.d !== 'string') return fail(sock, 'bad_message', 'fr needs w, h and d');
    const wait = v.last + frameMs - Date.now();
    if (wait > 0) { // too soon: only the newest frame is kept, and goes out when the cap allows
      v.pending = line;
      v.timer ??= setTimeout(() => { v.timer = null; if (v.pending) { const l = v.pending; v.pending = null; emit(sock, l); } }, wait);
      return;
    }
    emit(sock, line);
  }

  function emit(sock, line) {
    const v = sock.view;
    if (!v) return;
    v.last = Date.now();
    v.pending = null; // a newer frame went out first (a late timer): the held older one must not follow it
    for (const w of v.r.views) if (w.view.seat === v.seat && !w.view.pub) deliver(w, line);
  }

  function handle(sock, msg) {
    const t = msg.t;
    if (t === 'ping') return send(sock, { t: 'pong' });
    if (t === 'leave') return sock.view ? stopView(sock) : leaveRoom(sock, true);
    if (t === 'view') return startView(sock, msg);
    if (sock.view) {
      if (t === 'fr' && sock.view.pub) return publish(sock, msg);
      return fail(sock, 'view_only', 'a viewer connection only watches');
    }
    if (t === 'fr') return fail(sock, 'bad_message', 'frames travel on a viewer connection (view)');
    if (t === 'create' || t === 'join') {
      if (sock.room) return fail(sock, 'already_in_room', 'you are already in a room');
      sweep();
      const ip = addrOf(sock);
      if (t === 'create') {
        if (rooms.size >= maxRooms) return fail(sock, 'server_busy', 'server full');
        if (L.maxRoomsPerIp && !exempt(ip)) {
          let mine = 0;
          for (const x of rooms.values()) if (x.ip === ip) mine++;
          if (mine >= L.maxRoomsPerIp) return fail(sock, 'too_many_rooms', 'too many rooms from this address');
        }
        if (msg.n !== undefined && msg.n !== 2 && msg.n !== 3) return fail(sock, 'bad_message', 'n must be 2 or 3');
        const code = newCode();
        const common = { empty: null, views: new Set(), ip, active: Date.now() };
        rooms.set(code, msg.n === 3
          ? { n: 3, seats: [null, null, null], saved: [0, 0, 0], q: [[], [], []], next: [0, 0, 0], away: [false, false, false], ...common }
          : { n: 2, seats: [null, null], saved: [0, 0], q: [[], []], next: [0, 0], ...common });
        log(`room ${code} created`);
        return join(sock, code, rooms.get(code), 0);
      }
      const code = String(msg.room ?? '').trim().toUpperCase();
      // guessing a code: the wrong ones are counted per address; past the limit every join from it is refused for a while
      const g = L.badJoinsMax && !exempt(ip) ? (guesses.get(ip) ?? guesses.set(ip, { n: 0, since: 0, until: 0 }).get(ip)) : null;
      const now = Date.now();
      if (g && g.until > now) return fail(sock, 'too_many_attempts', 'too many wrong room codes: wait a minute and try again');
      const r = rooms.get(code);
      if (!r) {
        if (g) {
          if (now - g.since > L.badJoinsWindowMs) { g.n = 0; g.since = now; }
          if (++g.n > L.badJoinsMax) { g.until = now + L.badJoinsWindowMs; log('an address is guessing room codes: refused for a while'); return fail(sock, 'too_many_attempts', 'too many wrong room codes: wait a minute and try again'); }
        }
        return fail(sock, 'no_such_room', 'that room does not exist');
      }
      // the seat it asks for (coming back after a drop), otherwise the free one
      const want = Number.isInteger(msg.seat) && msg.seat >= 0 && msg.seat < r.n ? msg.seat : null;
      // a trio seat that only dropped is reserved for its player: a newcomer takes the lowest seat never held or released by a quit
      let seat = want !== null && !r.seats[want] ? want : r.seats.findIndex((s, i) => !s && !(r.away && r.away[i]));
      // a join with no seat (an app opened again) into a room with no free seat takes the lowest seat reserved for a dropped player
      if (seat < 0 && r.n === 3 && want === null) seat = r.seats.findIndex((s, i) => !s && r.away && r.away[i]);
      if (seat < 0) return fail(sock, 'room_full', r.n === 3 ? 'the room already has three players' : 'the room already has two players');
      return join(sock, code, r, seat);
    }
    if (!sock.room) return fail(sock, 'not_in_room', 'join a room first');
    const r = rooms.get(sock.room);
    if (t === 'voice') return voice ? voice.handle(sock, msg, { send, room: r }) : fail(sock, 'no_voice', 'this relay has no voice chat');
    r.active = Date.now();
    const me = sock.seat;
    const to = targets(r, me, msg);
    // a trio room: what goes out says who it is from; a pair room forwards the message as it came
    const out = r.n === 3 ? { ...msg, from: me } : msg;
    if (t === 'gf') {
      // a delivery: kept for each receiver until their joint save says it is in their game, and resent when they ask
      // bounded per seat: a client that never confirms (`sd`) cannot grow the relay's memory; it is closed with a reason, and the
      // receiver's queue keeps what it had (nothing is silently lost for an honest pair)
      for (const i of to) {
        const item = { ...out, id: ++r.next[i] };
        const size = JSON.stringify(item).length + 1;
        const held = L.maxQueueBytes ? r.q[i].reduce((n, it) => n + (sizes.get(it) ?? 0), 0) : 0; // at most maxQueueItems terms
        if ((L.maxQueueItems && r.q[i].length >= L.maxQueueItems) || (L.maxQueueBytes && held + size > L.maxQueueBytes)) {
          stats.queueDrops++;
          log(`delivery queue full (${r.q[i].length} items, ${held} bytes): the sender is closed`);
          r.next[i]--;
          stats.otherRefusals--; // refuse() counts it; the queue drops have their own counter
          sock.refuse('queue_full', 'too many unconfirmed deliveries');
          return;
        }
        sizes.set(item, size);
        r.q[i].push(item);
        send(r.seats[i], item);
      }
      return;
    }
    if (t === 'hi') {
      const n = int(msg.n) ?? 0;
      // this game was loaded again from its save n: what it sent after that save never happened (to either of the others)
      if (msg.f === true) for (let i = 0; i < r.n; i++) if (i !== me) r.q[i] = r.q[i].filter((it) => !((r.n === 2 || it.from === me) && int(it.b) !== null && it.b >= n));
      const from = int(msg.q) ?? 0;
      for (const it of r.q[me]) if (it.id > from) send(sock, it);
      // a game that already applied ids up to q (a room made again): new ids go on after it
      if (from > r.next[me]) r.next[me] = from;
    } else if (t === 'sd') {
      // a joint save: its number, and the deliveries now inside that game's save
      r.saved[me] = int(msg.n) ?? r.saved[me];
      const upto = int(msg.q);
      if (upto !== null) r.q[me] = r.q[me].filter((it) => it.id > upto);
    }
    // any other message is forwarded to the other seats (the game layer's messages: the relay does not read them)
    for (const i of to) send(r.seats[i], out);
  }

  const sweeper = L.roomIdleMs ? setInterval(sweepIdle, Math.max(50, Math.min(60_000, Math.floor(L.roomIdleMs / 2)))) : null;
  sweeper?.unref();
  // One counters line a minute: how many rooms, seats, viewers and voice slots, the bytes moved in the minute and the drops so far. No address, no room code.
  let lastIn = 0;
  let lastOut = 0;
  const report = () => {
    let seats = 0;
    let views = 0;
    for (const r of rooms.values()) { seats += occupied(r).length; views += r.views.size; }
    const d = (n) => Math.round(n / 1024);
    log(`stats rooms=${rooms.size} seats=${seats} views=${views} voice_slots=${voice?.slots?.() ?? 0} voice_queued=${voice?.queued?.() ?? 0} ` +
      `in_kb=${d(stats.bytesIn - lastIn)} out_kb=${d(stats.bytesOut - lastOut)} drops_queue=${stats.queueDrops} drops_backlog=${stats.backlogDrops} ` +
      `drops_rate=${stats.rateDrops} refusals_other=${stats.otherRefusals} rss_mb=${Math.round(process.memoryUsage.rss() / 1048576)}`);
    lastIn = stats.bytesIn;
    lastOut = stats.bytesOut;
  };
  const reporter = L.statsMs ? setInterval(report, L.statsMs) : null;
  reporter?.unref();

  const server = net.createServer((sock) => {
    const ip = addrOf(sock);
    if (L.maxConnsPerIp && !exempt(ip) && (conns.get(ip) ?? 0) >= L.maxConnsPerIp) { fail(sock, 'too_many_connections', 'too many connections from this address'); sock.end(); sock.on('error', () => {}); return; }
    conns.set(ip, (conns.get(ip) ?? 0) + 1);
    sock.setEncoding('utf8');
    sock.setNoDelay(true);
    sock.setTimeout(idleMs, () => sock.destroy());
    sock.room = null;
    sock.view = null;
    sock.on('drain', () => { const v = sock.view; if (v?.next) { const l = v.next; v.next = null; deliver(sock, l); } });
    let buf = '';
    let skipping = false;
    let bad = 0; // malformed lines in a row
    let closing = false; // refused and being closed: what it still sends is ignored
    const refuse = (code, text) => { closing = true; if (code === 'rate_limited') stats.rateDrops++; else stats.otherRefusals++; fail(sock, code, text); sock.end(); setTimeout(() => sock.destroy(), 2000).unref(); };
    sock.refuse = refuse;
    let tokens = L.maxMsgPerSec * 2; // the message budget: refilled at maxMsgPerSec a second, up to twice that
    let refilled = Date.now();
    const overRate = () => {
      if (!L.maxMsgPerSec) return false;
      const now = Date.now();
      tokens = Math.min(L.maxMsgPerSec * 2, tokens + (now - refilled) * L.maxMsgPerSec / 1000);
      refilled = now;
      return --tokens < 0;
    };
    sock.on('data', (chunk) => {
      if (closing) return;
      stats.bytesIn += chunk.length;
      buf += chunk;
      let nl;
      while ((nl = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, nl);
        buf = buf.slice(nl + 1);
        if (closing) return;
        if (skipping) { skipping = false; continue; }
        if (line.length > maxLine) return refuse('line_too_long', 'message too long');
        if (!line.trim()) continue;
        if (overRate()) return refuse('rate_limited', 'too many messages a second');
        let msg;
        try { msg = JSON.parse(line); } catch { msg = null; }
        if (!msg || typeof msg !== 'object' || Array.isArray(msg) || typeof msg.t !== 'string') {
          fail(sock, 'bad_message', 'expected a JSON object with "t"');
          if (L.badMessagesMax && ++bad >= L.badMessagesMax) return refuse('too_many_bad_messages', 'too many malformed messages');
          continue;
        }
        bad = 0;
        try { handle(sock, msg); } catch (e) { log(`handler error: ${e?.message}`); fail(sock, 'bad_message', 'the message could not be handled'); }
      }
      if (buf.length > maxLine) refuse('line_too_long', 'message too long');
    });
    sock.on('error', () => {});
    sock.on('close', () => {
      const n = (conns.get(ip) ?? 1) - 1;
      if (n > 0) conns.set(ip, n); else conns.delete(ip);
      stopView(sock);
      leaveRoom(sock, false);
    });
  });
  server.on('close', () => { clearInterval(sweeper); clearInterval(reporter); });

  return { server, rooms, stats, report };
}
