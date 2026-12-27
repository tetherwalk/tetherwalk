// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * The voice forwarder: a UDP socket beside the room relay that passes each player's voice packets to the other
 * seats of their room. Uses only Node's standard library (dgram, crypto). Protocol: docs/protocol.md, "Voice".
 * Created by index.mjs and driven by server.mjs through `handle` and `drop`.
 *
 * - A seat gets a voice token over its TCP relay line (`voice`); a UDP packet is accepted only with a live token, and only from
 *   the address that first proved it reads what is sent to it: the first hello is answered with a number, and the next one brings it
 *   back (anything else is dropped, and only that shorter answer goes to an address that has proved nothing: no reflection, no amplification).
 * - Room-scoped: a packet reaches the other seats of the same room that are in the voice chat, nobody else.
 * - Rate cap per seat (a token bucket over packets and bytes) and a size cap per packet.
 * - The payload is opaque: the forwarder never reads, logs or stores it (clients encrypt it end to end).
 * - A room's slots are released after idleMs in which none of its seats spoke and no game message went (keepalives do not count, and who
 *   only listens keeps the slot); maxSlots caps the voice seats of the whole
 *   server and the requests beyond it wait in a queue that is served as slots free up.
 * - A voice packet that reaches another seat counts as activity of its room, as a game message does; one that nobody is there to hear does not.
 */
import dgram from 'node:dgram';
import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { addressKey } from './server.mjs';

export const VERSION = 1;
export const T_AUDIO = 0x01; // client -> forwarder: a voice packet for the room
export const T_HELLO = 0x02; // client -> forwarder: bind this address (with the number it was answered) / keep the NAT mapping open (not forwarded)
export const T_AUDIO_OUT = 0x81; // forwarder -> client: a voice packet from `seat`
export const T_HELLO_ACK = 0x82; // forwarder -> client: your hello arrived, with your seat; with a number after it: say hello again with it
export const TOKEN_BYTES = 16;
export const IN_HEADER = 2 + TOKEN_BYTES + 2; // version, type, token, seq (u16 big-endian)
export const OUT_HEADER = 2 + 1 + 2; // version, type, seat, seq
const PROOF_BYTES = 8; // the number an address must bring back: with it the answer (13 bytes) is still shorter than the hello (20)

export const MAX_PACKET = 512; // bytes, header included (24 kbit/s Opus at 20 ms is about 60 B + FEC + a 16 B AEAD tag)
const RECV_BUFFER = 4 * 1024 * 1024; // bytes of the socket's receive buffer
export const RATE_PPS = 60; // packets per second per seat (20 ms frames are 50)
export const RATE_BURST = 25; // packets a seat may send at once after a pause (a jitter burst from its network)
export const RATE_BPS = 16_000; // bytes per second per seat (about 128 kbit/s, five times the default bitrate)
export const IDLE_MS = 600_000; // the voice slots of a room where nobody talked nor played for 10 minutes are released
export const MAX_SLOTS = 400; // voice seats held at once on the whole server
export const MAX_SLOTS_PER_IP = 64; // and by one address (32 pairs behind one carrier address), so that a few cannot take them all
const TOUCH_MS = 1000; // a voice somebody hears marks its room as in use at most this often (server.mjs, roomIdleMs)
const QUEUE_NEWS_MS = 1000; // the places in the queue are told at most this often: each change goes to everybody in it
const ERROR_LOG_MS = 60_000; // a socket error is logged at most this often (a peer can cause one per packet)

/**
 * Creates the forwarder; it listens only after `start`.
 * @param {object} [opts]
 * @param {(line: string) => void} [opts.log]
 * @param {number} [opts.maxPacket] largest accepted datagram, header included.
 * @param {number} [opts.pps] sustained packets per second per seat.
 * @param {number} [opts.burst] packets a seat may send at once after a pause.
 * @param {number} [opts.bps] sustained bytes per second per seat.
 * @param {number} [opts.idleMs] a slot with no voice for this long is released.
 * @param {number} [opts.maxSlots] voice seats held at once; further requests are queued.
 * @param {number} [opts.maxSlotsPerIp] voice seats one address may hold (0: no limit); its further requests wait in the queue.
 * @param {boolean} [opts.exemptLoopback] exempt loopback addresses from maxSlotsPerIp.
 * @param {number} [opts.sweepMs] how often idle slots are looked for.
 * @param {(why: 'rate', seat: number, code: string) => void} [opts.onDrop] called for each audio packet the rate cap sheds, with
 *   the sending seat: a relay whose event loop stalled receives the queued packets at once and sheds the ones past the burst allowance.
 * @returns {{handle: Function, drop: Function, start: (port?: number, host?: string) => Promise<number>, stop: () => Promise<void>,
 *   stats: object, slots: () => number, queued: () => number, port: number}}
 */
export function createVoiceForwarder({
  log = () => {}, onDrop = () => {}, maxPacket = MAX_PACKET, pps = RATE_PPS, burst = RATE_BURST, bps = RATE_BPS,
  idleMs = IDLE_MS, maxSlots = MAX_SLOTS, maxSlotsPerIp = MAX_SLOTS_PER_IP, exemptLoopback = true, sweepMs = Math.min(10_000, Math.max(20, idleMs / 4)),
} = {}) {
  const socket = dgram.createSocket('udp4');
  const byToken = new Map(); // token hex -> entry
  const bySock = new Map(); // relay socket -> entry
  const byRoom = new Map(); // room code -> Set<entry>
  const queue = []; // { sock, code, send, room } waiting for a slot, oldest first
  const stats = { rx: 0, fwd: 0, hello: 0, dropUnknown: 0, dropAddr: 0, dropRate: 0, dropSize: 0, released: 0 };
  let port = 0;
  let timer = null;
  const secret = randomBytes(32); // of this run: what an address must bring back is made from it, so nothing is kept for one that never answers
  const proof = (e, from) => createHmac('sha256', secret).update(`${e.token} ${from.address} ${from.port}`).digest().subarray(0, PROOF_BYTES);
  const budgets = new WeakMap(); // relay socket -> { tokens, bytes, at }: it outlives the token, or each new token would bring a new burst
  const byIp = new Map(); // address -> voice seats it holds
  let newsAt = 0; // when the queue was last told its places
  let newsTimer = null;
  let errorAt = -Infinity; // when a socket error was last logged

  const hasRoom = (sock) => {
    if (bySock.size >= maxSlots) return false;
    const ip = addressKey(sock.remoteAddress);
    if (!maxSlotsPerIp || (exemptLoopback && (ip.startsWith('127.') || ip === '::1'))) return true;
    return (byIp.get(ip) ?? 0) < maxSlotsPerIp;
  };

  // The other seats' relay sockets, to tell them who is in the voice chat
  const others = (room, sock) => room.seats.filter((s) => s && s !== sock && !s.destroyed);

  function grant(sock, code, send, room) {
    const token = randomBytes(TOKEN_BYTES);
    const hex = token.toString('hex');
    const now = Date.now();
    if (!budgets.has(sock)) budgets.set(sock, { tokens: burst, bytes: bps, at: now });
    const e = { token: hex, sock, code, send, room, addr: null, port: 0, ip: addressKey(sock.remoteAddress), budget: budgets.get(sock), lastAudio: now };
    byIp.set(e.ip, (byIp.get(e.ip) ?? 0) + 1);
    byToken.set(hex, e);
    bySock.set(sock, e);
    if (!byRoom.has(code)) byRoom.set(code, new Set());
    byRoom.get(code).add(e);
    send(sock, { t: 'voice', token: hex, port, seat: sock.seat });
    for (const o of others(room, sock)) send(o, { t: 'voice_peer', seat: sock.seat, on: true });
    return e;
  }

  // Takes a seat out of the voice chat; why: off (asked), left (its relay line went or left the room), idle, again (a new token)
  function release(sock, why) {
    const qi = queue.findIndex((q) => q.sock === sock);
    if (qi >= 0) queue.splice(qi, 1);
    const e = bySock.get(sock);
    if (!e) return false;
    bySock.delete(sock);
    byToken.delete(e.token);
    const held = byIp.get(e.ip) - 1;
    if (held > 0) byIp.set(e.ip, held); else byIp.delete(e.ip);
    const set = byRoom.get(e.code);
    set?.delete(e);
    if (set && !set.size) byRoom.delete(e.code);
    if (why === 'idle') { stats.released++; e.send(sock, { t: 'voice', off: true, why: 'idle' }); }
    if (why !== 'again') for (const o of others(e.room, sock)) e.send(o, { t: 'voice_peer', seat: sock.seat, on: false });
    if (why !== 'again') serveQueue();
    return true;
  }

  function serveQueue() {
    for (let i = 0; i < queue.length && bySock.size < maxSlots;) {
      const q = queue[i];
      const gone = q.sock.destroyed || q.sock.room !== q.code;
      if (!gone && !hasRoom(q.sock)) { i++; continue; } // its address holds its share: whoever is behind it goes first
      queue.splice(i, 1);
      if (!gone) grant(q.sock, q.code, q.send, q.room);
    }
    if (!queue.length || newsTimer) return;
    newsTimer = setTimeout(tellQueue, Math.max(0, newsAt + QUEUE_NEWS_MS - Date.now()));
    newsTimer.unref?.();
  }

  function tellQueue() {
    newsTimer = null;
    newsAt = Date.now();
    queue.forEach((q, i) => q.send(q.sock, { t: 'voice', queued: i + 1 }));
  }

  // The relay's hook: a `voice` message from a seated player. {t:'voice'} = join (or a new token, e.g. after a network change);
  // {t:'voice', off:true} = leave the voice chat.
  function handle(sock, msg, { send, room }) {
    const code = sock.room;
    if (msg.off === true) {
      release(sock, 'off');
      send(sock, { t: 'voice', off: true, why: 'off' });
      return;
    }
    if (bySock.has(sock)) { release(sock, 'again'); grant(sock, code, send, room); return; }
    if (!hasRoom(sock)) {
      if (!queue.some((q) => q.sock === sock)) queue.push({ sock, code, send, room });
      send(sock, { t: 'voice', queued: queue.findIndex((q) => q.sock === sock) + 1 });
      return;
    }
    grant(sock, code, send, room);
  }

  // The relay's hook: a seat's line closed or left its room
  function drop(sock) { release(sock, 'left'); }

  function refill(b, now) {
    const dt = (now - b.at) / 1000;
    b.at = now;
    b.tokens = Math.min(burst, b.tokens + dt * pps);
    b.bytes = Math.min(bps, b.bytes + dt * bps);
  }

  socket.on('message', (buf, rinfo) => {
    stats.rx++;
    if (!rinfo.port) { stats.dropAddr++; return; } // port 0 is legal in a UDP header and cannot be answered: sending to it throws
    if (buf.length < IN_HEADER || buf[0] !== VERSION || (buf[1] !== T_AUDIO && buf[1] !== T_HELLO)) { stats.dropUnknown++; return; }
    if (buf.length > maxPacket) { stats.dropSize++; return; }
    const e = byToken.get(buf.toString('hex', 2, 2 + TOKEN_BYTES));
    if (!e) { stats.dropUnknown++; return; }
    if (e.addr === null ? buf[1] !== T_HELLO : e.addr !== rinfo.address || e.port !== rinfo.port) { stats.dropAddr++; return; }
    const now = Date.now();
    const b = e.budget;
    refill(b, now);
    if (b.tokens < 1 || b.bytes < buf.length) {
      stats.dropRate++;
      if (buf[1] === T_AUDIO) onDrop('rate', e.sock.seat, e.code);
      return;
    }
    b.tokens -= 1;
    b.bytes -= buf.length;
    const seq = buf.readUInt16BE(2 + TOKEN_BYTES);
    if (buf[1] === T_HELLO) {
      stats.hello++;
      const ack = Buffer.from([VERSION, T_HELLO_ACK, e.sock.seat, seq >> 8, seq & 0xff]);
      if (e.addr === null) {
        const want = proof(e, rinfo);
        const said = buf.subarray(IN_HEADER);
        if (said.length !== PROOF_BYTES || !timingSafeEqual(said, want)) { socket.send(Buffer.concat([ack, want]), rinfo.port, rinfo.address); return; }
        e.addr = rinfo.address; e.port = rinfo.port;
      }
      socket.send(ack, e.port, e.addr);
      return;
    }
    e.lastAudio = now;
    const out = Buffer.allocUnsafe(OUT_HEADER + buf.length - IN_HEADER);
    out[0] = VERSION; out[1] = T_AUDIO_OUT; out[2] = e.sock.seat; // the seat as it is now (a promoted host is seat 0)
    out.writeUInt16BE(seq, 3);
    buf.copy(out, OUT_HEADER, IN_HEADER);
    let heard = false;
    for (const o of byRoom.get(e.code) ?? []) {
      if (o === e || o.addr === null) continue;
      stats.fwd++;
      heard = true;
      socket.send(out, o.port, o.addr);
    }
    if (heard && now - e.room.active >= TOUCH_MS) e.room.active = now;
  });
  // the code only: the message carries the address of the player it was going to
  socket.on('error', (err) => {
    if (Date.now() - errorAt < ERROR_LOG_MS) return;
    errorAt = Date.now();
    log(`voice socket error: ${err.code ?? err.name}`);
  });

  function sweep() {
    const now = Date.now();
    for (const set of [...byRoom.values()]) {
      const seats = [...set];
      const used = Math.max(seats[0].room.active ?? 0, ...seats.map((e) => e.lastAudio));
      if (now - used > idleMs) for (const e of seats) release(e.sock, 'idle');
    }
  }

  // The system's default receive buffer (often 208 KB) overflows in the bursts of a busy server: 8-10 % of the packets lost at 500 rooms,
  // none with this one. The system may give less (Linux: net.core.rmem_max): voice still works, so it is only said.
  function roomForBursts() {
    let given = 0;
    try {
      socket.setRecvBufferSize(RECV_BUFFER);
      given = socket.getRecvBufferSize() / (process.platform === 'linux' ? 2 : 1); // Linux tells twice what it holds for packets
    } catch { /* refused whole: the default stays */ }
    if (given < RECV_BUFFER) log(`voice: the system gives ${Math.round(given / 1024)} KB of receive buffer of the ${RECV_BUFFER / 1024} asked for: voices may cut out with many rooms (Linux: raise net.core.rmem_max)`);
  }

  function start(listenPort = 0, host = '0.0.0.0') {
    return new Promise((res, rej) => {
      socket.once('error', rej);
      socket.bind(listenPort, host, () => {
        socket.off('error', rej);
        port = socket.address().port;
        timer = setInterval(sweep, sweepMs);
        timer.unref?.();
        roomForBursts();
        log(`voice forwarder listening on udp ${host}:${port}`);
        res(port);
      });
    });
  }

  function stop() {
    clearInterval(timer);
    clearTimeout(newsTimer);
    return new Promise((r) => socket.close(r));
  }

  return { handle, drop, start, stop, stats, slots: () => bySock.size, queued: () => queue.length, get port() { return port; } };
}
