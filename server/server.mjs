// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * Room relay for the co-op mod. Uses only Node's standard library (net).
 *
 * Protocol: docs/protocol.md (one JSON message per line; two seats per room, seat 0 is the host;
 * a trio room, `create {n:3}`, has three). The relay forwards game messages without reading them,
 * except the few it needs for delivery bookkeeping (`gf`, `hi`, `sd`; a `gf` with `uid` is answered `ga`) and the viewer channel (`view`, `fr`).
 * Used by index.mjs (the executable) and by the tests.
 */
import { writeState, readState, createStateWriter, ID_JUMP } from './restart.mjs';
import { isUid, memory, remember, forget, promote, release } from './deliveries.mjs';
import { askPairKey, isKey, pairOfKey, pairRoom } from './pairkeys.mjs';
import net from 'node:net';
import { createHash, randomInt, randomBytes } from 'node:crypto';

export const MAX_LINE = 65536; // longest accepted line, in characters
export const IDLE_MS = 120_000; // a connection that sends nothing for this long is closed
export const SEAT_SILENT_MS = 4_000; // a seat not heard for this long goes back to the player who names it (players send twice a second)
export const MAX_ROOMS = 1000; // rooms held at once
export const PROTO = 4; // the protocol version a current client names in create and join (`v`)
const STRIKE_MEMORY_MS = 24 * 3600_000; // how long an address that was locked out keeps its count of lockouts
const MAX_GUESS_ENTRIES = 100_000; // addresses remembered for wrong codes; past it the oldest is forgotten
const CLOSED_PAIR_MS = 24 * 3600_000; // how long a pair whose room the operator closed cannot have it made again by its key
const NO_PAIR = '0'.repeat(64); // in the mark of a closed room that had no pair key
export const ROOM_TTL_MS = 24 * 3600_000; // how long a room with no connected seat is kept for its players to come back
const LATER_MAX = 4; // secrets one guest's seat keeps for who took it with the room code after its first holder
const newSecret = () => randomBytes(12).toString('hex');
const RELAY_ONLY = new Set(['joined', 'error', 'promoted', 'peer_joined', 'peer_left', 'trio', 'voice_peer', 'viewing', 'viewers', 'pong', 'removed', 'ga', 'got', 'looked']); // never forwarded
const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // no 0/O or 1/I

export const FRAME_MS = 66; // the viewer channel: at most about 15 frames a second from one publisher
export const MAX_VIEWS = 24; // viewer connections of one room
export const MAX_PRIVATE_VIEWS = 4; // of a private picture, apart from those: viewers of one room, and publishers
export const MAX_FRAME = 48 * 1024; // and 48 KB a frame (the encoded line)
const MAX_SIDE = 512; // no game's picture is larger, on either side (battle_codec.gd)
const isFrame = (m) => [m.w, m.h].every((n) => Number.isInteger(n) && n >= 1 && n <= MAX_SIDE) && typeof m.z === 'string' && m.z.length <= 16
  && typeof m.d === 'string' && (m.i === undefined || isCount(m.i));
const isCount = (n) => Number.isInteger(n) && n >= 1 && n <= 0x7fffffff;
const pidOf = (key) => createHash('sha256').update(`pid ${key}`).digest('hex').slice(0, 16); // a seat's secret, named without giving it away

// Public-server limits; each one can be set by an environment variable in index.mjs (see server/README.md).
// 0 turns a limit off. A loopback address (127.x, ::1) is exempt from the per-address limits unless exemptLoopback is false.
export const LIMITS = {
  // The per-address numbers leave room for many homes behind one carrier address (CGNAT); the totals below hold the server
  maxRoomsPerIp: 64, // rooms one address may hold at once (a room counts for the address that created it)
  roomSpareMs: 10 * 60_000, // at that cap, the address's oldest room with nobody in it for this long and nothing waiting makes way for the new one
  maxConnsPerIp: 256, // connections one address may hold at once (players, their viewers and phones)
  maxMsgPerSec: 400, // messages a connection may send a second, sustained (a burst of twice that is allowed): the game sends a few small lines per frame
  roomIdleMs: 2 * 3600_000, // a room with a seat connected but no game message, nor a voice another seat hears, for this long: its connections are closed, the room is kept empty for roomTtlMs (pings do not count)
  badJoinsMax: 20, // wrong room codes one address may try ...
  badJoinsWindowMs: 60_000, // ... in this window; past it every join from that address is refused for the same time,
  badJoinsMaxLockMs: 900_000, // and twice as long each time it happens again within a day, up to this
  guessGlobalMax: 200, // wrong codes from all addresses together in one window; past it each address gets a single wrong code before its lockout
  maxConns: 6000, // connections open at once, all addresses together
  muteMs: 300_000, // a connection (not a viewer) from which nothing has arrived for this long is closed, even while things are being sent to it
  noRoomMs: 60_000, // a connection that is in no room and watches none for this long is closed, pings or not (never later than idleMs)
  badMessagesMax: 20, // consecutive malformed lines before the connection is dropped
  // Memory bounds. An honest room sends 0.2-1 KB/s of game lines and a `gf` delivery is a few dozen bytes; a joint save (`sd`)
  // clears the queue every few minutes. So the caps sit orders of magnitude above honest use and only a client that never acks reaches them.
  maxQueueItems: 2000, // unconfirmed `gf` deliveries kept for one seat (about 30 minutes at one a second, with no save)
  maxQueueBytes: 1024 * 1024, // and their total size (a delivery line is at most maxLine, so this holds at least 16 of the largest)
  maxBacklogBytes: 4 * 1024 * 1024, // bytes written to one socket and not yet taken by its peer: past it the slow socket is closed (the seat is kept, the deliveries wait)
  maxPartialBytes: 64 * 1024 * 1024, // unfinished lines of all connections together: past it whoever holds over 4 KB of one is closed
  maxBytesPerSec: 1024 * 1024, // bytes a connection may send a second, sustained (a burst of four times that): a viewer channel sends up to 720 KB
  maxTotalBytes: 32 * 1024 * 1024, // queued deliveries and unread bytes of the whole process (so the per-seat caps cannot add up past the container's memory)
  pairKeyGapMs: 60_000, // a room is given at most one new pair key in this long (pairkeys.mjs)
  statsMs: 60_000, // one counters line a minute through `log` (0 turns it off)
};

/**
 * What the per-address limits count: an IPv4 address as it is; an IPv6 one by its /64, the part one home or server holds whole
 * (otherwise each new address inside it would start with fresh limits).
 * @param {string|undefined} addr a socket's remoteAddress
 * @returns {string}
 */
export function addressKey(addr) {
  const a = String(addr ?? '').replace(/^::ffff:/, '').replace(/%.*$/, '');
  if (!a.includes(':') || a === '::1') return a;
  const [head, tail] = a.split('::');
  const left = head ? head.split(':') : [];
  const right = tail ? tail.split(':') : [];
  const all = tail === undefined ? left : [...left, ...Array(Math.max(0, 8 - left.length - right.length)).fill('0'), ...right];
  return all.slice(0, 4).join(':') + '::/64';
}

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
 * @param {number} [opts.codeLength] characters of a new room code.
 * @param {number} [opts.minProto] create and join with an older protocol version (`v`, none counts as 0) are refused.
 * @param {boolean} [opts.requireViewKey] a `view` without the room's secret is refused (a wrong secret always is).
 * @param {boolean} [opts.maintenance] start refusing new rooms (also `setMaintenance`).
 * Any key of LIMITS can also be passed to override it (0 turns a limit off).
 * @returns {{server: import('node:net').Server, rooms: Map, stats: object, report: () => void}}
 */
export function createServer({ codeLength = 4, minProto = 0, requireViewKey = false, maintenance = false, log = () => {}, maxRooms = MAX_ROOMS, idleMs = IDLE_MS, seatSilentMs = SEAT_SILENT_MS, maxLine = MAX_LINE, roomTtlMs = ROOM_TTL_MS, frameMs = FRAME_MS, closedPairMs = CLOSED_PAIR_MS, voice = null, exemptLoopback = true, ...limitOpts } = {}) {
  const L = { ...LIMITS, ...Object.fromEntries(Object.entries(limitOpts).filter(([, v]) => v !== undefined)) };
  const conns = new Map(); // address -> open connections
  const guesses = new Map(); // address -> { n: wrong codes in the window, since, until: refused until, strikes: lockouts so far }
  const allGuesses = { n: 0, since: 0 }; // wrong codes of all addresses in the current window
  // The rooms the operator closed, as the state file keeps them: [hash of the pair key (NO_PAIR without one), until when, room code].
  // `meet` refuses the pair until then. A file that holds a room beside its mark does not bring it back, and no other room gets the code
  let marks = [];
  const closedPair = (pair) => marks.some(([p, until]) => p === pair && until > Date.now());
  const closedCode = (code) => marks.some((m) => m[2] === code);
  let closedToNew = !!maintenance;
  // long codes or a required view key mean a public server: a proxy on this machine would hand every player a loopback address
  if (exemptLoopback && (codeLength > 4 || requireViewKey)) log('warning: loopback addresses are exempt from the per-address limits; on a public server set EXEMPT_LOOPBACK=0 (required behind a local proxy)');
  let writer = null; // keeps the state file, once persist() is called
  let stale = false; // the file read holds something that was not taken back: persist() writes it again
  const changed = (urgent) => writer?.touch(urgent);
  let open = 0; // connections held
  const addrOf = (sock) => addressKey(sock.remoteAddress);
  const exempt = (ip) => exemptLoopback && (ip.startsWith('127.') || ip === '::1' || ip === '');
  // code -> { n: 2|3, seats: [socket|null, socket|null(, socket|null)] (seat 0 is the host), saved: the last joint save of each seat,
  //           q: the deliveries waiting for each seat, next: their last id, empty: when it was left empty,
  //           views: the viewer connections of the room (they hold no seat), ip: the address that created it, active: the last game message }
  const rooms = new Map();
  // Counters for the one-line-a-minute report: no address and no room code in them. The drop counts are totals since the start.
  // what a delivery takes: its text, and about 40 bytes for each value in it (3 bytes of `{},` take 75 in memory)
  const cost = (text) => text.length + 1 + 40 * (text.match(/[{[,]/g)?.length ?? 0);
  const sizes = new WeakMap(); // queued delivery -> its line size
  const answers = new WeakMap(); // queued delivery whose sender is still to be told `ga` -> what tells it
  const stats = { bytesIn: 0, bytesOut: 0, queueDrops: 0, backlogDrops: 0, rateDrops: 0, otherRefusals: 0, badCodes: 0 };

  // A socket whose peer does not read: past maxBacklogBytes it is closed with a logged reason, never grown without bound.
  // Its seat is kept like any dropped connection (the deliveries wait for its return), so an honest slow phone only reconnects.
  // What all queues and all unread sockets hold: counted once a second, and added to as deliveries are queued. Past the total,
  // only whoever already holds much is turned away (an honest seat holds tens of bytes)
  const SHARE_QUEUE = 4096;
  const SHARE_BACKLOG = 64 * 1024;
  let heldTotal = 0;
  let partial = 0; // characters of unfinished lines, all connections
  const overTotal = (more = 0) => !!L.maxTotalBytes && heldTotal + more > L.maxTotalBytes;
  const send = (sock, msg) => {
    if (!sock || sock.destroyed) return;
    if (L.maxBacklogBytes && (sock.writableLength > L.maxBacklogBytes || (sock.writableLength > SHARE_BACKLOG && overTotal()))) {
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
  const count = (v) => (Number.isInteger(v) && v >= 0 && v <= 2 ** 52 ? v : null); // what the state file takes, with room to go on

  const tooLong = (text) => text.length * 3 > maxLine && Buffer.byteLength(text) > maxLine; // the limit is in bytes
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
      for (let i = 0; i < codeLength; i++) c += ALPHABET[randomInt(ALPHABET.length)];
      if (!rooms.has(c) && !closedCode(c) && ![...rooms.values()].some((r) => r.invite === c)) return c;
    }
  }

  // A room whose players dropped is kept (they come back to their seat, the deliveries wait) for roomTtlMs
  function sweep() {
    const now = Date.now();
    for (const [code, r] of rooms) if (r.empty && now - r.empty > roomTtlMs) { rooms.delete(code); changed(); log('a room expired'); }
    const left = marks.filter(([, until]) => until > now);
    if (left.length < marks.length) { marks = left; changed(); }
    for (const [ip, g] of guesses) if (g.until <= now && now - g.since > L.badJoinsWindowMs && (!g.strikes || now - g.until > STRIKE_MEMORY_MS)) guesses.delete(ip);
  }

  // A room whose seats are connected but silent (no game message nor heard voice for roomIdleMs): its players are told and dropped. The room stays,
  // empty, with its seat secrets and deliveries, like one whose players dropped (roomTtlMs, and it can make way under a cap).
  function sweepIdle() {
    if (!L.roomIdleMs) return;
    const now = Date.now();
    for (const r of rooms.values()) {
      if (r.empty || now - r.active <= L.roomIdleMs) continue;
      const gone = [...r.seats, ...r.views].filter(Boolean);
      if (r.away) r.away = r.away.map((a, i) => a || !!r.seats[i]); // a trio's seats stay their players'
      r.seats = r.seats.map(() => null);
      r.empty = now;
      changed();
      log('a room was put away (idle)');
      for (const s of gone) {
        stopView(s);
        s.room = null;
        voice?.drop(s);
        fail(s, 'room_idle', 'nobody played in this room for a long time: join it again to carry on');
        s.end();
        setTimeout(() => s.destroy(), 2000).unref();
      }
    }
  }

  // the open viewers that came in with this seat secret
  const dropViews = (r, key) => { for (const s of [...r.views]) if (key && s.view.key === key) { stopView(s); s.destroy(); } };

  // quit: the player left on purpose ("leave"); otherwise their connection dropped and the seat waits for them
  function leaveRoom(sock, quit) {
    const code = sock.room;
    if (!code) return;
    voice?.drop(sock);
    sock.room = null;
    sock.loose = Date.now();
    const r = rooms.get(code);
    if (!r) return;
    r.active = Date.now();
    // the host's seat taken with the room code alone: its leaving ends nothing, the host is still expected with its secret
    if (sock.seat === 0 && !sock.owner) quit = false;
    // nor does it in a guest's seat somebody else held first: only its own secret goes
    if (quit && sock.seat > 0 && !sock.first) { dropLater(r, sock.seat, sock.key); quit = false; }
    changed(quit); // leaving on purpose forgets secrets and deliveries: soon
    if (r.n === 3) return leaveTrio(sock, code, r, quit);
    r.seats[sock.seat] = null;
    if (quit) { dropKeys(r, sock.seat); forget(r, sock.seat); } // whoever left on purpose can watch the room no more
    const other = r.seats[1 - sock.seat];
    if (!other && quit) { rooms.delete(code); log('a room closed'); return; }
    if (!other) { r.empty = Date.now(); return; }
    send(other, quit ? { t: 'peer_left', quit: true } : { t: 'peer_left' });
    if (!quit) return;
    // the pair is over: what was kept for it goes, and if the host left the one who remains becomes it
    Object.assign(r, { saved: [0, 0], q: [[], []], next: [0, 0] });
    if (sock.seat === 0) {
      r.seats = [other, null];
      if (r.vk[1] !== other.key) dropViews(r, r.vk[1]);
      r.vk = [other.key, null, null]; // of a seat with several holders, the one who is here
      r.later = [[], [], []];
      promote(r);
      other.seat = 0;
      other.owner = true;
      send(other, { t: 'promoted' });
    }
  }

  // A guest's seat has its first holder's secret (`vk`) and, in `later`, one for each who sat there afterwards with the room code alone,
  // oldest first: none of them is told another's. Whoever comes back with a secret ends the ones given after it, so the code alone never
  // gets the seat back over somebody who was there before.
  const seatOf = (r, k) => { const i = r.vk.indexOf(k); return i >= 0 ? i : r.later.findIndex((l) => l.includes(k)); };
  const dropLater = (r, seat, from) => {
    const i = r.later[seat].indexOf(from);
    if (i >= 0) for (const k of r.later[seat].splice(i)) dropViews(r, k);
  };
  const dropKeys = (r, seat) => {
    for (const k of [r.vk[seat], ...r.later[seat]]) dropViews(r, k);
    r.vk[seat] = null;
    r.later[seat] = [];
  };

  // The secret of whoever takes a guest's seat: the one shown (`shown`), the first holder's when the seat has none yet or the pair's key
  // said who it is (`friend`), else a new one of its own.
  function guestKey(r, sock, seat, v, shown, friend) {
    const l = r.later[seat];
    if (shown && shown !== r.vk[seat]) { dropLater(r, seat, l[l.indexOf(shown) + 1]); sock.first = false; return shown; }
    sock.first = !!shown || friend || !r.vk[seat];
    if (sock.first) {
      dropLater(r, seat, l[0]);
      if (v && !r.vk[seat]) { r.vk[seat] = newSecret(); changed(true); }
      return r.vk[seat];
    }
    if (!v) return null;
    if (l.length >= LATER_MAX) dropLater(r, seat, l.at(-1));
    l.push(newSecret());
    changed(true);
    return l.at(-1);
  }

  // A seat that leaves a trio room is freed. Nobody is promoted (seat numbers stay: the game layer decides who plays);
  // both other seats get peer_left and then `trio`. Leaving on purpose forgets what was kept for the seat.
  function leaveTrio(sock, code, r, quit) {
    const seat = sock.seat;
    r.seats[seat] = null;
    r.away[seat] = !quit; // a seat that only dropped stays reserved for its player until they quit or the room closes
    if (!occupied(r).length) {
      if (quit) { rooms.delete(code); log('a room closed'); } else r.empty = Date.now();
      return;
    }
    if (quit) {
      dropKeys(r, seat);
      r.saved[seat] = 0; r.q[seat] = []; r.next[seat] = 0; forget(r, seat);
    }
    for (const i of occupied(r)) send(r.seats[i], quit ? { t: 'peer_left', quit: true, seat } : { t: 'peer_left', seat });
    trioNews(r, quit ? 'quit' : 'left', seat);
  }

  // Who holds a seat, as told to the other one of a pair: made from the seat's secret (which it does not give away), so it is the same after a
  // reconnection with that secret and another one for anybody else and in every other room. Only between two that have a secret.
  const pid = (to, of) => (to.key && of?.key ? { pid: pidOf(of.key) } : {});

  // `peer`: what `joined` would say, that another seat of the room is taken. No name, seat number or secret goes with it
  const looked = (sock, r, seat) => send(sock, { t: 'looked', peer: occupied(r).some((i) => i !== seat) });

  // `shown`: the seat's secret the connection showed; `friend`: it showed the pair's key (`meet`). Seat 0 of a room that already has a host secret, taken without it (the room
  // code alone, while the host is away), plays as before but is not the host's: it is not told the secret and cannot remove anybody.
  function join(sock, code, r, seat, v, { shown = null, friend = false } = {}) {
    sock.owner = seat === 0 && (!!shown || !r.vk[0]);
    changed();
    if (seat === 0) {
      if (v && !r.vk[0]) changed(true); // a new secret soon: its player is about to be given it
      if (v) r.vk[0] ??= newSecret();
      sock.key = sock.owner ? r.vk[0] : null;
    } else sock.key = guestKey(r, sock, seat, v, shown, friend);
    r.seats[seat] = sock;
    if (occupied(r).length > 1) r.met = true; // two have played here: what waits in it is worth keeping
    r.have = null; // whoever was asked about the pair key: both ask again
    if (r.away) r.away[seat] = false;
    r.empty = null;
    r.active = Date.now();
    sock.room = code;
    sock.seat = seat;
    sock.greeted = false; // until its `hi`, its deliveries wait in the queue: a new one sent now would overtake those the `hi` brings
    // a client that names a protocol version gets the seat's secret for the viewer channel (older ones get the answer they know)
    // `ga: true` in the join: the client keeps and sends again what is not answered `ga`, so it is told that this relay answers
    const key = { ...(v && sock.key ? { vk: sock.key } : {}), ...(sock.ga ? { ga: true } : {}) };
    if (r.n === 3) {
      const others = occupied(r).filter((i) => i !== seat);
      send(sock, { t: 'joined', room: code, host: seat === 0, peer: others.length > 0, saved: Math.min(...occupied(r).map((i) => r.saved[i])), n: 3, seat, ...key });
      for (const i of others) send(r.seats[i], { t: 'peer_joined', seat });
      return trioNews(r, 'joined', seat);
    }
    const other = r.seats[1 - seat];
    send(sock, { t: 'joined', room: code, host: seat === 0, peer: !!other, saved: Math.min(...r.saved), ...key, ...pid(sock, other) });
    if (other) send(other, { t: 'peer_joined', ...pid(other, sock) });
  }

  const lockedOut = (sock) => {
    const ip = addrOf(sock);
    const g = L.badJoinsMax && !exempt(ip) ? guesses.get(ip) : null;
    return !!g && g.until > Date.now();
  };
  const tooMany = (sock) => { fail(sock, 'too_many_attempts', 'too many wrong room codes: wait and try again'); return null; };

  // Counts a wrong code (or a `meet` refused as room_full) of this address; true when it is now locked out
  function wrongCode(sock) {
    const ip = addrOf(sock);
    const g = L.badJoinsMax && !exempt(ip) ? guesses.get(ip) : null;
    const now = Date.now();
    stats.badCodes++;
    if (L.badJoinsMax && !exempt(ip)) {
      if (now - allGuesses.since > L.badJoinsWindowMs) { allGuesses.n = 0; allGuesses.since = now; }
      const attacked = L.guessGlobalMax && ++allGuesses.n > L.guessGlobalMax;
      if (attacked && allGuesses.n === L.guessGlobalMax + 1) log('many wrong room codes from all addresses together: one try each for a while');
      const e = g ?? { n: 0, since: 0, until: 0, strikes: 0 };
      if (!g) {
        if (guesses.size >= MAX_GUESS_ENTRIES) guesses.delete(guesses.keys().next().value);
        guesses.set(ip, e);
      }
      if (e.strikes && now - e.until > STRIKE_MEMORY_MS) e.strikes = 0;
      if (now - e.since > L.badJoinsWindowMs) { e.n = 0; e.since = now; }
      if (++e.n > (attacked ? 1 : L.badJoinsMax)) {
        e.until = now + Math.min(L.badJoinsWindowMs * 2 ** e.strikes, Math.max(L.badJoinsMaxLockMs || Infinity, L.badJoinsWindowMs));
        e.strikes++;
        e.n = 0;
        log('an address is guessing room codes: refused for a while');
        return true;
      }
    }
    return false;
  }

  // Where a typed code leads. A room somebody was removed from (`invite`) is reached only by its newest invitation code: its own code
  // then works for nobody but the players who stayed, by their secret.
  function doorOf(code) {
    const r = rooms.get(code);
    if (r && !r.invite) return code;
    for (const [c, x] of rooms) if (x.invite === code) return c;
    return null;
  }

  // The host takes a person out (`remove`): by the host seat's own connection, or by one in no room with the code and that seat's secret
  function removePlayer(sock, msg) {
    let code = sock.room;
    if (code && !(sock.seat === 0 && sock.owner)) return fail(sock, 'not_host', 'only the host can remove a player');
    if (!code) {
      if (lockedOut(sock)) return tooMany(sock);
      code = String(msg.room ?? '').trim().toUpperCase();
      const own = typeof msg.k === 'string' && msg.k && rooms.has(code) ? seatOf(rooms.get(code), msg.k) : -1;
      if (own < 0) return wrongCode(sock) ? tooMany(sock) : fail(sock, 'no_such_room', 'that room does not exist');
      if (own !== 0) return fail(sock, 'not_host', 'only the host can remove a player');
    }
    const r = rooms.get(code);
    const seat = int(msg.seat);
    if (seat === null || seat < 1 || seat >= r.n) return fail(sock, 'bad_message', 'seat must be a guest seat of the room');
    const gone = r.seats[seat];
    const had = !!(gone || r.vk[seat]);
    const stay = r.vk.flatMap((k, i) => (i === seat ? [] : [k, ...r.later[i]]));
    for (const s of [...r.views]) if (!stay.includes(s.view.key)) { stopView(s); s.destroy(); }
    r.invite = newCode();
    if (gone) {
      voice?.drop(gone);
      gone.room = null;
      gone.loose = Date.now();
      fail(gone, 'removed', 'the host removed you from this room');
      setTimeout(() => gone.destroy(), 2000).unref(); // time to read why, and to close by itself
    }
    r.seats[seat] = null;
    dropKeys(r, seat);
    r.q[seat] = [];
    r.next[seat] = 0;
    forget(r, seat);
    delete r.pair; // the removed player holds the pair key too
    r.have = null;
    r.active = Date.now();
    if (r.n === 3) {
      r.saved[seat] = 0;
      r.away[seat] = false;
      if (had) {
        for (const i of occupied(r)) send(r.seats[i], { t: 'peer_left', quit: true, seat });
        trioNews(r, 'quit', seat);
      }
    } else {
      r.saved = [0, 0];
      if (had && r.seats[0]) send(r.seats[0], { t: 'peer_left', quit: true });
    }
    if (!occupied(r).length) r.empty ??= Date.now();
    changed(true);
    log('a player was removed by the host');
    send(sock, { t: 'removed', seat, invite: r.invite });
  }

  // The room of a code somebody typed. Guessing one is limited: the wrong codes are counted per address, by `join` and `view` together;
  // past the limit every code from it is refused for a while. No room: the refusal is already sent.
  function findRoom(sock, code, key) {
    if (lockedOut(sock)) return tooMany(sock);
    const r = rooms.get(typeof key === 'string' && key && rooms.has(code) && seatOf(rooms.get(code), key) >= 0 ? code : doorOf(code));
    if (r) return r;
    if (wrongCode(sock)) return tooMany(sock);
    fail(sock, 'no_such_room', 'that room does not exist');
    return null;
  }

  // The viewer channel: `view {room, seat, pub?}` on a connection of its own, which takes no seat. It receives the `fr` frames of
  // `seat`'s screen; with pub:true it is the connection that publishes them (its `fr {w,h,z,d}` goes out with from: seat).
  // `private: true` is the partner's screen in a room of two: only who sits in `seat` now publishes it and only who sits in the other seat
  // now receives it, each shown by their secret, which is always asked for. The answer says `private` too: an app shares no screen without it.
  // A publisher is for one partner, fixed as it opens: the one it names in `to` (their `pid`), else whoever sits there then.
  // A publisher that is not private is told how many plain viewers its seat has, `viewers` in its `viewing` and `viewers {n}` at each change:
  // while nobody watches it need not send. Frames it sends all the same are passed on as before.
  function startView(sock, msg) {
    if (sock.room || sock.view) return fail(sock, 'already_in_room', 'you are already in a room');
    sweep();
    const r = findRoom(sock, String(msg.room ?? '').trim().toUpperCase(), msg.k);
    if (!r) return;
    const seat = int(msg.seat);
    if (seat === null || seat < 0 || seat >= r.n) return fail(sock, 'bad_message', 'seat must be a seat of the room');
    // the seat's own secret to publish its screen, any seat's of the room to watch
    const mine = typeof msg.k === 'string' && msg.k && (msg.pub === true ? seatOf(r, msg.k) === seat : seatOf(r, msg.k) >= 0);
    if (!mine && (msg.k !== undefined || requireViewKey)) return fail(sock, 'view_denied', 'this device is not a player of that room');
    const own = msg.private === true; // one's own seat to publish, the other's to watch; a seat whose player dropped is still theirs
    const from = msg.pub === true ? seat : 1 - seat;
    if (own && !(r.n === 2 && mine && seatOf(r, msg.k) === from && [undefined, msg.k].includes(r.seats[from]?.key))) {
      return fail(sock, 'view_denied', 'this device is not a player of that room');
    }
    // the kinds are counted apart: plain viewers never take the place of the partner's
    const alike = [...r.views].filter((w) => w.view.own === own && (!own || w.view.pub === (msg.pub === true))).length;
    if (alike >= (own ? MAX_PRIVATE_VIEWS : MAX_VIEWS)) return fail(sock, 'room_full', 'too many viewers in that room');
    const there = own && msg.pub === true ? r.seats[1 - seat]?.key : null;
    const whom = own && msg.pub === true ? (typeof msg.to === 'string' && msg.to) || (there ? pidOf(there) : '') : '';
    sock.view = { r, key: msg.k, seat, pub: msg.pub === true, own, whom, last: 0, pending: null, timer: null, next: null, due: 0, told: 0 };
    r.views.add(sock);
    const typed = String(msg.room).trim().toUpperCase();
    // the room's own code, as `joined` answers it, also when the invitation code was typed
    const counted = sock.view.pub && !own ? { viewers: watching(r, seat) } : {};
    send(sock, { t: 'viewing', room: rooms.get(typed) === r ? typed : doorOf(typed), seat, pub: sock.view.pub, ...(own ? { private: true } : {}), ...counted });
    if (!own && !sock.view.pub) tellWatched(r, seat);
  }

  // The plain viewers of a seat, and the word of it to who publishes that seat's plain picture
  const watching = (r, seat) => [...r.views].filter((w) => !w.view.own && !w.view.pub && w.view.seat === seat).length;
  function tellWatched(r, seat) {
    const n = watching(r, seat);
    for (const p of r.views) if (p.view.pub && !p.view.own && p.view.seat === seat) send(p, { t: 'viewers', n });
  }

  function stopView(sock) {
    const v = sock.view;
    if (!v) return;
    sock.view = null;
    sock.loose = Date.now();
    v.r.views.delete(sock);
    clearTimeout(v.timer);
    if (v.own && v.pub) dropPictures(v);
    if (!v.own && !v.pub) tellWatched(v.r, v.seat);
  }

  // A private publisher went: what waits for its viewers is dropped. A viewer that may still have a picture on the way (one not confirmed, or
  // bytes not sent) is cut off, which empties this server's buffers for it; its app connects again if it still wants one
  function dropPictures({ r, seat }) {
    for (const w of [...r.views]) {
      const v = w.view;
      if (!v || v.pub || !v.own || v.seat !== seat || !(v.due || v.next || w.writableLength)) continue;
      v.next = null;
      stopView(w);
      w.resetAndDestroy();
    }
  }

  // A reader that is behind gets only the newest frame once it can take more
  function deliver(sock, line) {
    if (sock.destroyed) return;
    if (sock.writableNeedDrain) { sock.view.next = line; return; }
    sock.write(line);
  }

  // What a frame may carry and nothing else. `i` (a private one, 1 and up): its number, for the viewer's `got`
  function publish(sock, msg) {
    const v = sock.view;
    if (!isFrame(msg)) return fail(sock, 'bad_message', `fr needs w and h (1 to ${MAX_SIDE}), z and d`);
    const { w, h, z, d, i } = msg;
    const line = JSON.stringify({ t: 'fr', w, h, z, d, ...(v.own && i ? { i } : {}), from: v.seat }) + '\n';
    if (line.length > MAX_FRAME) return fail(sock, 'frame_too_big', `a frame is at most ${MAX_FRAME} bytes`);
    const wait = v.last + frameMs - Date.now();
    if (wait > 0) { // too soon: only the newest frame is kept, and goes out when the cap allows
      v.pending = [line, i];
      v.timer ??= setTimeout(() => { v.timer = null; if (v.pending) emit(sock, ...v.pending); }, wait);
      return;
    }
    emit(sock, line, i);
  }

  function emit(sock, line, i) {
    const v = sock.view;
    if (!v) return;
    v.last = Date.now();
    v.pending = null; // a newer frame went out first (a late timer): the held older one must not follow it
    // a private one: from who sits there now to who sits in the other seat now, looked at for every frame, and only if that is whom it was
    // opened for
    if (v.own && (!v.key || v.r.seats[v.seat]?.key !== v.key)) return;
    const there = v.own ? v.r.seats[1 - v.seat]?.key : null;
    const to = there && pidOf(there) === v.whom ? there : null;
    let seen = 0;
    if (!v.own || to) for (const w of v.r.views) if (w.view.seat === v.seat && !w.view.pub && w.view.own === v.own && (!v.own || w.view.key === to)) { deliver(w, line); numbered(w.view, i ?? 0); seen++; }
    if (v.own && i && !seen) send(sock, { t: 'got', i }); // nobody is there to say it: the publisher does not wait for them
  }

  // What a private viewer may confirm: above `told`, up to `due`, the last one it was sent
  function numbered(v, i) {
    if (!v.due || i <= v.due) v.told = i - 1; // nothing was owed, or another publisher counts from the start
    v.due = i;
  }

  // A private viewer has the frame `i`: its publisher is told, once, and only while the two still sit there. Of a frame it was not sent, nothing
  function got(sock, msg) {
    const v = sock.view;
    if (!isCount(msg.i) || msg.i <= v.told || msg.i > v.due) return;
    v.told = msg.i; // a slow line may owe two
    if (msg.i === v.due) v.due = 0;
    const [to, by] = [v.r.seats[v.seat]?.key, v.r.seats[1 - v.seat]?.key];
    if (!to || v.key !== by) return;
    for (const p of v.r.views) if (p.view.pub && p.view.own && p.view.seat === v.seat && p.view.key === to) send(p, { t: 'got', i: msg.i });
  }

  function handle(sock, msg) {
    const t = msg.t;
    if (t === 'ping') return send(sock, { t: 'pong' });
    if (t === 'leave') return sock.view ? stopView(sock) : leaveRoom(sock, true);
    if (t === 'view') return startView(sock, msg);
    if (sock.view) {
      if (t === 'fr' && sock.view.pub) return publish(sock, msg);
      if (t === 'got' && sock.view.own && !sock.view.pub) return got(sock, msg);
      return fail(sock, 'view_only', 'a viewer connection only watches');
    }
    if (t === 'fr') return fail(sock, 'bad_message', 'frames travel on a viewer connection (view)');
    if (t === 'remove') return removePlayer(sock, msg);
    // `waiting`: is the other of a pair in its room now? Only the two hold the key, and its proof is enough: the key is not sent. Nothing is
    // made and nothing is joined. The asker's own seat (a connection of theirs still held, another device) is not the other: `sk` and `seat`
    // name it; a secret this room does not know has no seat in it, and its number may be the other's by now (they move to seat 0 when the
    // first one leaves). Who sends neither cannot be told apart
    if (t === 'waiting') {
      if (sock.room) return fail(sock, 'already_in_room', 'you are already in a room');
      if (!isKey(msg.have)) return fail(sock, 'bad_message', 'have must be 64 hex digits');
      sweep();
      const pair = createHash('sha256').update(msg.have.toLowerCase()).digest('hex'); // as pairkeys.mjs keeps it
      const code = closedPair(pair) ? null : pairRoom(rooms, pair);
      const r = code ? rooms.get(code) : null;
      const own = typeof msg.sk === 'string' && msg.sk ? (r ? seatOf(r, msg.sk) : -1) : int(msg.seat);
      return send(sock, { t: 'waiting', here: Boolean(r) && r.seats.some((s, i) => s && i !== own) });
    }
    // `look` is a `join` that stops before the seat: the same answers to what is wrong, counted the same
    if (t === 'create' || t === 'join' || t === 'meet' || t === 'look') {
      if (t === 'meet' && rooms.get(sock.room)?.n === 3) return fail(sock, 'not_available', 'a room of three has no pair key');
      if (sock.room) return fail(sock, 'already_in_room', 'you are already in a room');
      const v = int(msg.v) ?? 0;
      sock.ga = msg.ga === true;
      if (v < minProto) return fail(sock, 'update_required', 'this version of the game is too old to play on this server: update the app');
      sweep();
      const ip = addrOf(sock);
      // `meet`: the room of the pair that holds this key; with none, one is made for it as `create` would
      let pair = null;
      let met = null;
      if (t === 'meet') {
        if (!isKey(msg.k)) return fail(sock, 'bad_message', 'k must be 64 hex digits');
        pair = pairOfKey(msg.k);
        // a pair whose room the operator closed does not get it made again by the key
        if (closedPair(pair)) return fail(sock, 'no_such_room', 'no room with that code');
        met = pairRoom(rooms, pair);
      }
      if (t === 'create' || (t === 'meet' && !met)) {
        const n = t === 'create' ? msg.n : 2;
        if (n !== undefined && n !== 2 && n !== 3) return fail(sock, 'bad_message', 'n must be 2 or 3');
        if (closedToNew) return fail(sock, 'maintenance', 'the server is closing for maintenance: no new rooms for now');
        if (L.maxRoomsPerIp && !exempt(ip)) {
          let mine = 0;
          let spare = null; // an app closed without leaving keeps its room for a day: the one empty the longest makes way (its players can make another)
          for (const [c, x] of rooms) {
            if (x.ip !== ip) continue;
            mine++;
            if (x.empty && Date.now() - x.empty > L.roomSpareMs && x.q.every((q) => !q.length) && (!spare || x.empty < rooms.get(spare).empty)) spare = c;
          }
          if (mine === L.maxRoomsPerIp && spare) { rooms.delete(spare); changed(); log('a room closed (its address made a new one)'); } else if (mine >= L.maxRoomsPerIp) return fail(sock, 'too_many_rooms', 'too many rooms from this address');
        }
        // a full server: the room empty the longest makes way (pairs that closed the game without leaving keep theirs for a day)
        if (rooms.size >= maxRooms) {
          let spare = null;
          for (const [c, x] of rooms) if (x.empty && Date.now() - x.empty > L.roomSpareMs && (!x.met || x.q.every((q) => !q.length)) && (!spare || x.empty < rooms.get(spare).empty)) spare = c;
          if (!spare) return fail(sock, 'server_busy', 'server full');
          rooms.delete(spare);
          changed();
          log('a room closed (the server was full)');
        }
        const code = newCode();
        const common = { ...memory(n === 3 ? 3 : 2), empty: null, views: new Set(), ip, active: Date.now(), vk: [null, null, null], later: [[], [], []] };
        rooms.set(code, n === 3
          ? { n: 3, seats: [null, null, null], saved: [0, 0, 0], q: [[], [], []], next: [0, 0, 0], away: [false, false, false], ...common }
          : { n: 2, seats: [null, null], saved: [0, 0], q: [[], []], next: [0, 0], ...common });
        if (pair) rooms.get(code).pair = pair;
        log('a room was created');
        changed(true);
        // the guest of a pair who arrives first takes its own seat, so that the host's is left to the host
        return join(sock, code, rooms.get(code), pair && msg.seat === 1 ? 1 : 0, v);
      }
      const code = met ?? String(msg.room ?? '').trim().toUpperCase();
      const secret = met ? msg.sk : msg.k; // in `meet` the pair key is `k`, the seat's secret `sk`
      const k = typeof secret === 'string' ? secret : '';
      const known = k ? rooms.get(code) : null;
      const own = known ? seatOf(known, k) : -1;
      if (own >= 0) {
        if (t === 'look') return looked(sock, known, own);
        const held = known.seats[own];
        if (held) { leaveRoom(held, false); held.destroy(); }
        return join(sock, code, known, own, v, { shown: k });
      }
      const claimed = int(msg.seat) ?? int(msg.was);
      const at = met ?? doorOf(code); // the room's own code from here on: what `joined` answers
      const held = k ? rooms.get(at) : null;
      const wrong = !met && held?.vk.some(Boolean) // the pair key already says who it is: a stale seat secret is no guess
        && (claimed === null || claimed === undefined || held.vk[claimed]);
      // a pair key cannot be guessed, so the lockout that other people's guesses put on a shared address does not stand in its way
      const r = met ? rooms.get(met) : findRoom(sock, wrong ? '' : code);
      if (!r) return;
      // the seat it asks for (coming back after a drop), otherwise the free one
      const want = Number.isInteger(msg.seat) && msg.seat >= 0 && msg.seat < r.n ? msg.seat : null;
      const was = Number.isInteger(msg.was) && msg.was >= 0 && msg.was < r.n ? msg.was : null;
      // a phone that changed network (Wi-Fi to mobile data) left a connection nobody closed, kept open by what is forwarded to it: its
      // player, back by a new one and naming the seat, gets it instead of `room_full`. A join that names no seat frees none.
      const old = r.seats[want ?? was];
      if (old && Date.now() - old.heard > seatSilentMs) {
        if (t === 'look') return looked(sock, r, want ?? was);
        log('a silent seat went back to its player');
        leaveRoom(old, false);
        old.destroy();
      }
      // a trio seat that only dropped is reserved for its player: a newcomer takes the lowest seat never held or released by a quit
      let seat = want !== null && !r.seats[want] ? want : r.seats.findIndex((s, i) => !s && !(r.away && r.away[i]));
      // `was`: the seat an app that was closed remembers. Its own seat goes back to it (a trio: while it is reserved), so in a room of two
      // the guest who comes back first leaves the host's seat to the host; else the rules below
      if (want === null && was !== null && !r.seats[was] && (r.n === 2 || (r.away && r.away[was]))) seat = was;
      // a join with no seat (an app opened again) into a room with no free seat takes the lowest seat reserved for a dropped player
      if (seat < 0 && r.n === 3 && want === null) seat = r.seats.findIndex((s, i) => !s && r.away && r.away[i]);
      if (seat < 0 && met && (lockedOut(sock) || wrongCode(sock))) return tooMany(sock);
      if (seat < 0) return fail(sock, 'room_full', r.n === 3 ? 'the room already has three players' : 'the room already has two players');
      return t === 'look' ? looked(sock, r, seat) : join(sock, at, r, seat, v, { friend: !!met });
    }
    if (!sock.room) return fail(sock, 'not_in_room', 'join a room first');
    const r = rooms.get(sock.room);
    // a guest's seat taken with the code alone in a room that is already a pair's: a new key would end the one the pair meets with
    if (t === 'pairkey' && r.pair && [sock, r.seats[1]].some((s) => s?.seat === 1 && !s.first)) return undefined;
    if (t === 'pairkey') return askPairKey(sock, r, sock.seat, msg, { gapMs: L.pairKeyGapMs, send, fail, changed, log });
    if (t === 'voice') return voice ? voice.handle(sock, msg, { send, room: r }) : fail(sock, 'no_voice', 'this relay has no voice chat');
    if (RELAY_ONLY.has(t)) return fail(sock, 'bad_message', 'only the relay says that');
    r.active = Date.now();
    const me = sock.seat;
    const to = targets(r, me, msg);
    // a trio room: what goes out says who it is from; a pair room forwards the message as it came
    const out = r.n === 3 ? { ...msg, from: me } : msg;
    if (t === 'gf') {
      // a delivery: kept for each receiver until their joint save says it is in their game, and resent when they ask
      // bounded per seat: a client that never confirms (`sd`) cannot grow the relay's memory; it is closed with a reason, and the
      // receiver's queue keeps what it had (nothing is silently lost for an honest pair)
      const { uid, ...body } = out; // the sender's name for the delivery is between it and the relay: not forwarded
      if (uid !== undefined) {
        if (!isUid(uid)) return fail(sock, 'bad_message', 'uid must be 8 to 32 hex digits');
        // a repeat: what the relay already holds is not given again. One not yet safe is answered when it is
        if (r.seen[me].includes(uid)) { if (!r.unsaved[me].has(uid)) send(sock, { t: 'ga', uid }); return; }
      }
      const plan = to.map((i) => {
        const item = { ...body, id: r.next[i] + 1 };
        return { i, item, size: cost(JSON.stringify(item)) };
      });
      const held = (i) => (L.maxQueueBytes || L.maxTotalBytes ? r.q[i].reduce((n, it) => n + (sizes.get(it) ?? 0), 0) : 0); // at most maxQueueItems terms
      const full = ({ i, size }) => {
        const bytes = held(i);
        return (L.maxQueueItems && r.q[i].length >= L.maxQueueItems) || (L.maxQueueBytes && bytes + size > L.maxQueueBytes) || (bytes + size > SHARE_QUEUE && overTotal(size));
      };
      const dropped = (i) => {
        stats.queueDrops++;
        return `delivery queue full (${r.q[i].length} items, ${held(i)} bytes)`;
      };
      // a named delivery is taken by all its receivers or by none; its sender keeps it, so the connection stays
      const no = uid === undefined ? undefined : plan.find(full);
      if (no) {
        const why = dropped(no.i);
        if (!sock.fullLogged) { sock.fullLogged = true; log(`${why}: a delivery is refused for now`); }
        send(sock, { t: 'error', code: 'queue_full', msg: 'too many unconfirmed deliveries', uid });
        return;
      }
      let onItsWay = false;
      for (const p of plan) {
        const { i, item, size } = p;
        if (uid === undefined && full(p)) {
          log(`${dropped(i)}: the sender is closed`);
          stats.otherRefusals--; // refuse() counts it; the queue drops have their own counter
          sock.refuse('queue_full', 'too many unconfirmed deliveries');
          return;
        }
        r.next[i]++;
        sizes.set(item, size);
        r.q[i].push(item);
        heldTotal += size;
        const seat = r.seats[i];
        if (seat?.greeted) { send(seat, item); onItsWay ||= !seat.destroyed; }
        changed(true);
      }
      if (uid === undefined) return;
      remember(r, me, uid);
      // `ga` makes the sender forget it. Once it is on its way to a receiver, or with no state file, at once; while the only copy is
      // in this process's memory, when the state file holds it (or the receiver's `hi` takes it, below)
      if (onItsWay || !writer) return send(sock, { t: 'ga', uid });
      r.unsaved[me].add(uid);
      const answer = () => { const seat = release(r, uid); if (seat >= 0) send(r.seats[seat], { t: 'ga', uid }); };
      for (const { item } of plan) answers.set(item, answer);
      writer.after(answer);
      return;
    }
    if (t === 'hi') {
      const n = int(msg.n) ?? 0;
      // this game was loaded again from its save n: what it sent after that save never happened (to either of the others)
      if (msg.f === true) {
        for (let i = 0; i < r.n; i++) if (i !== me) r.q[i] = r.q[i].filter((it) => !((r.n === 2 || it.from === me) && int(it.b) !== null && it.b >= n));
        changed(true);
      }
      const from = count(msg.q) ?? 0;
      // a game that already applied ids up to q (a room made again): new ids go on after it, and what waits here was numbered from the
      // start, so none of it is in that game yet
      if (from > r.next[me]) {
        r.next[me] = from;
        for (const it of r.q[me]) it.id = ++r.next[me];
        changed(true);
      }
      const again = r.q[me].filter((it) => it.id > from);
      if (again.reduce((n, it) => n + (sizes.get(it) ?? 0), 0) > SHARE_QUEUE && !sock.mayReplay()) return sock.refuse('rate_limited', 'the same deliveries were asked for too often');
      for (const it of again) send(sock, it);
      for (const it of r.q[me]) answers.get(it)?.(); // they have left the relay: their senders need not wait for the state file
      sock.greeted = true;
    } else if (t === 'sd') {
      // a joint save: its number, and the deliveries now inside that game's save
      r.saved[me] = count(msg.n) ?? r.saved[me];
      const upto = int(msg.q);
      if (upto !== null) r.q[me] = r.q[me].filter((it) => it.id > upto);
      changed(true);
    }
    // any other message is forwarded to the other seats (the game layer's messages: the relay does not read them)
    for (const i of to) send(r.seats[i], out);
  }

  // The socket timeout restarts on every write: a peer that is gone but still has things forwarded to it never reaches it. This does.
  // It also closes, without a word, whoever only holds a connection: in no room and watching none. An honest client joins at once.
  const live = new Set();
  const noRoomMs = L.noRoomMs ? Math.min(L.noRoomMs, idleMs || Infinity) : 0;
  const shortest = Math.min(L.muteMs || Infinity, noRoomMs || Infinity);
  const muteSweeper = shortest < Infinity ? setInterval(() => {
    const now = Date.now();
    for (const s of live) {
      if (s.view) continue;
      if ((L.muteMs && now - s.heard > L.muteMs) || (noRoomMs && !s.room && now - s.loose > noRoomMs)) s.destroy();
    }
  }, Math.max(50, Math.min(10_000, Math.floor(shortest / 2)))) : null;
  muteSweeper?.unref();

  const counter = L.maxTotalBytes ? setInterval(() => {
    let n = 0;
    for (const r of rooms.values()) for (const q of r.q) for (const it of q) n += sizes.get(it) ?? 0;
    for (const s of live) n += s.writableLength;
    heldTotal = n;
  }, 1000) : null;
  counter?.unref();
  const sweeper = L.roomIdleMs ? setInterval(sweepIdle, Math.max(50, Math.min(60_000, Math.floor(L.roomIdleMs / 2)))) : null;
  sweeper?.unref();
  // rooms past their time, and old counts of wrong codes, also go on a relay that nobody is asking anything of
  const expiry = setInterval(sweep, Math.max(50, Math.min(60_000, Math.floor(Math.min(roomTtlMs, L.badJoinsWindowMs || roomTtlMs) / 2))));
  expiry.unref();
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
      `drops_rate=${stats.rateDrops} refusals_other=${stats.otherRefusals} bad_codes=${stats.badCodes} rss_mb=${Math.round(process.memoryUsage.rss() / 1048576)}`);
    lastIn = stats.bytesIn;
    lastOut = stats.bytesOut;
  };
  const reporter = L.statsMs ? setInterval(report, L.statsMs) : null;
  reporter?.unref();

  const onConnection = (sock) => {
    const ip = addrOf(sock);
    if (L.maxConns && open >= L.maxConns) { fail(sock, 'server_busy', 'server full'); sock.end(); sock.on('error', () => {}); setTimeout(() => sock.destroy(), 2000).unref(); return; }
    if (L.maxConnsPerIp && !exempt(ip) && (conns.get(ip) ?? 0) >= L.maxConnsPerIp) { fail(sock, 'too_many_connections', 'too many connections from this address'); sock.end(); sock.on('error', () => {}); setTimeout(() => sock.destroy(), 2000).unref(); return; }
    conns.set(ip, (conns.get(ip) ?? 0) + 1);
    sock.setEncoding('utf8');
    sock.setNoDelay(true);
    sock.setTimeout(idleMs, () => sock.destroy());
    open++;
    live.add(sock);
    sock.room = null;
    sock.view = null;
    sock.heard = Date.now();
    sock.loose = sock.heard; // since when it has been in no room
    sock.on('drain', () => { const v = sock.view; if (v?.next) { const l = v.next; v.next = null; deliver(sock, l); } });
    let buf = '';
    let mine = 0; // of `partial`
    let byteTokens = L.maxBytesPerSec * 4;
    let bytesAt = Date.now();
    let replays = 0; // `hi` answered with much, lately
    let replayAt = 0;
    sock.mayReplay = () => { const now = Date.now(); if (now - replayAt > 10_000) { replays = 0; replayAt = now; } return ++replays <= 5; };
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
      sock.heard = Date.now();
      stats.bytesIn += chunk.length;
      if (L.maxBytesPerSec && !exempt(ip)) {
        const now = Date.now();
        byteTokens = Math.min(L.maxBytesPerSec * 4, byteTokens + (now - bytesAt) * L.maxBytesPerSec / 1000) - chunk.length;
        bytesAt = now;
        if (byteTokens < 0) return refuse('rate_limited', 'too many bytes a second');
      }
      buf += chunk;
      let nl;
      while ((nl = buf.indexOf('\n')) >= 0) {
        const line = buf.slice(0, nl);
        buf = buf.slice(nl + 1);
        if (closing) return;
        if (skipping) { skipping = false; continue; }
        if (tooLong(line)) return refuse('line_too_long', 'message too long');
        if (overRate()) return refuse('rate_limited', 'too many messages a second');
        if (!line.trim()) continue;
        let msg;
        try { msg = JSON.parse(line); } catch { msg = null; }
        if (!msg || typeof msg !== 'object' || Array.isArray(msg) || typeof msg.t !== 'string') {
          fail(sock, 'bad_message', 'expected a JSON object with "t"');
          if (L.badMessagesMax && ++bad >= L.badMessagesMax) return refuse('too_many_bad_messages', 'too many malformed messages');
          continue;
        }
        bad = 0;
        try { handle(sock, msg); } catch (e) { log(`handler error: ${e?.name}`); fail(sock, 'bad_message', 'the message could not be handled'); }
        // a look is one question: whatever the answer, the connection ends with it
        if (msg.t === 'look' && !sock.room && !sock.view) { closing = true; sock.end(); setTimeout(() => sock.destroy(), 2000).unref(); return; }
      }
      partial += buf.length - mine;
      mine = buf.length;
      if (tooLong(buf) || (L.maxPartialBytes && mine > 4096 && partial > L.maxPartialBytes)) refuse('line_too_long', 'message too long');
    });
    sock.on('error', () => {});
    sock.on('close', () => {
      open--;
      partial -= mine;
      mine = 0;
      buf = '';
      live.delete(sock);
      const n = (conns.get(ip) ?? 1) - 1;
      if (n > 0) conns.set(ip, n); else conns.delete(ip);
      stopView(sock);
      leaveRoom(sock, false);
    });
  };
  const server = net.createServer(onConnection);
  server.on('close', () => { clearInterval(sweeper); clearInterval(expiry); clearInterval(muteSweeper); clearInterval(reporter); });

  // refuse new rooms while the running ones carry on (before stopping the server)
  const setMaintenance = (on) => { closedToNew = !!on; log(`maintenance ${closedToNew ? 'on: no new rooms' : 'off'}`); };
  // counts only: no room code, no address
  const status = () => {
    let players = 0;
    let views = 0;
    for (const r of rooms.values()) { players += occupied(r).length; views += r.views.size; }
    return { rooms: rooms.size, players, viewers: views, connections: open, maintenance: closedToNew, proto: PROTO, uptime_s: Math.round(process.uptime()) };
  };

  // The state file (restart.mjs): the rooms as they stand, every seat to be taken again. The address that made a room is not kept.
  const record = (code, r) => ({ code, n: r.n, saved: r.saved, next: r.next, q: r.q, vk: r.vk,
    ...(r.later.some((l) => l.length) ? { later: r.later } : {}),
    ...(r.seen.some((s) => s.length) ? { seen: r.seen } : {}),
    ...(r.met ? { met: true } : {}),
    ...(r.pair ? { pair: r.pair } : {}), // the hash of the pair key's hash, never the key
    ...(r.invite ? { invite: r.invite } : {}),
    ...(r.n === 3 ? { away: r.away.map((a, i) => a || !!r.seats[i]) } : {}) }); // a connected seat stays its player's
  function* records() { for (const [code, r] of rooms) yield record(code, r); }

  // the last write of an orderly stop: nothing is written after it
  function saveState(file) {
    writer?.stop();
    const out = [...records()];
    writeState(file, out, { closed: marks });
    log(`${out.length} rooms saved for the next start`);
  }

  function loadState(file) {
    let n = 0;
    const { rooms: kept, unplanned, closed, expired } = readState(file, log, roomTtlMs);
    stale = expired;
    for (const [pair, until, code] of closed) {
      if (code !== undefined) { marks.push([pair, until, code]); continue; }
      // a mark that names no room (an older file) means the pair's rooms that this file holds, and from here on only those
      const held = kept.filter((r) => r.pair === pair).map((r) => r.code);
      for (const c of held.length ? held : ['']) marks.push([pair, until, c]);
    }
    for (const { code, ...saved } of kept) {
      if (rooms.size >= maxRooms) break;
      if (closedCode(code)) { stale = true; continue; } // closed while the file was being written: it holds both
      // a crash: ids given out after the last write may already be in a partner's game, which would drop them if given again
      if (unplanned) saved.next = saved.next.map((x) => x + ID_JUMP);
      for (const q of saved.q) for (const item of q) sizes.set(item, cost(JSON.stringify(item)));
      rooms.set(code, { later: [[], [], []], ...saved, ...memory(saved.n, saved.seen), seats: saved.q.map(() => null), empty: Date.now(), views: new Set(), ip: null, active: Date.now() });
      n++;
    }
    if (n) log(`${n} rooms back from before the ${unplanned ? 'crash' : 'restart'}`);
  }

  // From here on the file follows the rooms. Rooms brought back are written at once, so another crash starts from their new ids.
  function persist(file, opts = {}) {
    if (rooms.size || stale) {
      try { writeState(file, [...records()], { unplanned: true, closed: marks }); } catch (e) { log(`the rooms could not be saved (${e.code ?? e.name})`); }
    }
    writer = createStateWriter({ file, records, closed: () => marks, log, ...opts });
    return writer;
  }

  // For the operator (admin.mjs, a socket on this machine only): enough to pick a room out and close it, nothing that says who is in it
  const list = () => [...rooms].map(([code, r]) => ({ room: code, seats: r.n, players: occupied(r).length, viewers: r.views.size,
    waiting: r.q.reduce((n, q) => n + q.length, 0), quiet_s: Math.max(0, Math.round((Date.now() - r.active) / 1000)) }));

  // Closes a room for good, by its code or its current invitation code: everybody in it is told and dropped, what waited in it is gone,
  // and for CLOSED_PAIR_MS its pair key makes no room again and its code is given to none (kept in the state file, when there is one). False
  // when there is no such room.
  // `onDisk` is called once a restart or a crash cannot bring the room back (at once without a state file; never if it cannot be written).
  function closeRoom(asked, onDisk = () => {}) {
    const want = String(asked ?? '').trim().toUpperCase();
    const code = rooms.has(want) ? want : [...rooms].find(([, r]) => r.invite === want)?.[0];
    if (!code) return false;
    const r = rooms.get(code);
    const gone = [...r.seats, ...r.views].filter(Boolean);
    marks.push([r.pair ?? NO_PAIR, Date.now() + closedPairMs, code]);
    rooms.delete(code);
    if (writer) writer.after(onDisk, true); else onDisk();
    log('a room was closed by the operator');
    for (const s of gone) {
      stopView(s);
      s.room = null;
      voice?.drop(s);
      fail(s, 'room_closed', 'the server\'s operator closed this room');
      setTimeout(() => s.destroy(), 2000).unref(); // time to read why, and to close by itself
    }
    return true;
  }

  // the size of everything the relay keeps, for the soak (soak.mjs)
  const kept = () => {
    let views = 0;
    let queued = 0;
    for (const r of rooms.values()) { views += r.views.size; for (const q of r.q) queued += q.length; }
    return { rooms: rooms.size, views, queued, addresses: conns.size, guesses: guesses.size, sockets: live.size };
  };

  return { server, onConnection, rooms, stats, report, setMaintenance, status, saveState, loadState, persist, kept, list, closeRoom };
}
