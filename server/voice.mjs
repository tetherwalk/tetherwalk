// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * The voice forwarder: a UDP socket beside the room relay that passes each player's voice packets to the other
 * seats of their room. Uses only Node's standard library (dgram, crypto). Protocol: docs/protocol.md, "Voice".
 * Created by index.mjs and driven by server.mjs through `handle` and `drop`.
 *
 * - A seat gets a voice token over its TCP relay line (`voice`); a UDP packet is accepted only with a live token, and only from
 *   the address that first used it (anything else is dropped without an answer: no reflection, no amplification).
 * - Room-scoped: a packet reaches the other seats of the same room that are in the voice chat, nobody else.
 * - Rate cap per seat (a token bucket over packets and bytes) and a size cap per packet.
 * - The payload is opaque: the forwarder never reads, logs or stores it (clients encrypt it end to end).
 * - A slot is released after idleMs without voice packets (keepalives do not count); maxSlots caps the voice seats of the whole
 *   server and the requests beyond it wait in a queue that is served as slots free up.
 */
import dgram from 'node:dgram';
import { randomBytes } from 'node:crypto';

export const VERSION = 1;
export const T_AUDIO = 0x01; // client -> forwarder: a voice packet for the room
export const T_HELLO = 0x02; // client -> forwarder: bind this address / keep the NAT mapping open (not forwarded)
export const T_AUDIO_OUT = 0x81; // forwarder -> client: a voice packet from `seat`
export const T_HELLO_ACK = 0x82; // forwarder -> client: your hello arrived (UDP works), with your seat
export const TOKEN_BYTES = 16;
export const IN_HEADER = 2 + TOKEN_BYTES + 2; // version, type, token, seq (u16 big-endian)
export const OUT_HEADER = 2 + 1 + 2; // version, type, seat, seq

export const MAX_PACKET = 512; // bytes, header included (24 kbit/s Opus at 20 ms is about 60 B + FEC + a 16 B AEAD tag)
export const RATE_PPS = 60; // packets per second per seat (20 ms frames are 50)
export const RATE_BURST = 25; // packets a seat may send at once after a pause (a jitter burst from its network)
export const RATE_BPS = 16_000; // bytes per second per seat (about 128 kbit/s, five times the default bitrate)
export const IDLE_MS = 600_000; // a voice slot with no voice for 10 minutes is released
export const MAX_SLOTS = 400; // voice seats held at once on the whole server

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
 * @param {number} [opts.sweepMs] how often idle slots are looked for.
 * @param {(why: 'rate', seat: number, code: string) => void} [opts.onDrop] called for each audio packet the rate cap sheds, with
 *   the sending seat: a relay whose event loop stalled receives the queued packets at once and sheds the ones past the burst allowance.
 * @returns {{handle: Function, drop: Function, start: (port?: number, host?: string) => Promise<number>, stop: () => Promise<void>,
 *   stats: object, slots: () => number, queued: () => number, port: number}}
 */
export function createVoiceForwarder({
  log = () => {}, onDrop = () => {}, maxPacket = MAX_PACKET, pps = RATE_PPS, burst = RATE_BURST, bps = RATE_BPS,
  idleMs = IDLE_MS, maxSlots = MAX_SLOTS, sweepMs = Math.min(10_000, Math.max(20, idleMs / 4)),
} = {}) {
  const socket = dgram.createSocket('udp4');
  const byToken = new Map(); // token hex -> entry
  const bySock = new Map(); // relay socket -> entry
  const byRoom = new Map(); // room code -> Set<entry>
  const queue = []; // { sock, code, send, room } waiting for a slot, oldest first
  const stats = { rx: 0, fwd: 0, hello: 0, dropUnknown: 0, dropAddr: 0, dropRate: 0, dropSize: 0, released: 0 };
  let port = 0;
  let timer = null;

  // The other seats' relay sockets, to tell them who is in the voice chat
  const others = (room, sock) => room.seats.filter((s) => s && s !== sock && !s.destroyed);

  function grant(sock, code, send, room) {
    const token = randomBytes(TOKEN_BYTES);
    const hex = token.toString('hex');
    const now = Date.now();
    const e = { token: hex, sock, code, send, room, addr: null, port: 0, tokens: burst, bytes: bps, at: now, lastAudio: now };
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
    const set = byRoom.get(e.code);
    set?.delete(e);
    if (set && !set.size) byRoom.delete(e.code);
    if (why === 'idle') { stats.released++; e.send(sock, { t: 'voice', off: true, why: 'idle' }); }
    if (why !== 'again') for (const o of others(e.room, sock)) e.send(o, { t: 'voice_peer', seat: sock.seat, on: false });
    if (why !== 'again') serveQueue();
    return true;
  }

  function serveQueue() {
    while (queue.length && bySock.size < maxSlots) {
      const q = queue.shift();
      if (q.sock.destroyed || q.sock.room !== q.code) continue;
      grant(q.sock, q.code, q.send, q.room);
    }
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
    if (bySock.size >= maxSlots) {
      if (!queue.some((q) => q.sock === sock)) queue.push({ sock, code, send, room });
      send(sock, { t: 'voice', queued: queue.findIndex((q) => q.sock === sock) + 1 });
      return;
    }
    grant(sock, code, send, room);
  }

  // The relay's hook: a seat's line closed or left its room
  function drop(sock) { release(sock, 'left'); }

  function refill(e, now) {
    const dt = (now - e.at) / 1000;
    e.at = now;
    e.tokens = Math.min(burst, e.tokens + dt * pps);
    e.bytes = Math.min(bps, e.bytes + dt * bps);
  }

  socket.on('message', (buf, rinfo) => {
    stats.rx++;
    if (buf.length < IN_HEADER || buf[0] !== VERSION || (buf[1] !== T_AUDIO && buf[1] !== T_HELLO)) { stats.dropUnknown++; return; }
    if (buf.length > maxPacket) { stats.dropSize++; return; }
    const e = byToken.get(buf.toString('hex', 2, 2 + TOKEN_BYTES));
    if (!e) { stats.dropUnknown++; return; }
    if (e.addr === null) { e.addr = rinfo.address; e.port = rinfo.port; }
    else if (e.addr !== rinfo.address || e.port !== rinfo.port) { stats.dropAddr++; return; }
    const now = Date.now();
    refill(e, now);
    if (e.tokens < 1 || e.bytes < buf.length) {
      stats.dropRate++;
      if (buf[1] === T_AUDIO) onDrop('rate', e.sock.seat, e.code);
      return;
    }
    e.tokens -= 1;
    e.bytes -= buf.length;
    const seq = buf.readUInt16BE(2 + TOKEN_BYTES);
    if (buf[1] === T_HELLO) {
      stats.hello++;
      socket.send(Buffer.from([VERSION, T_HELLO_ACK, e.sock.seat, seq >> 8, seq & 0xff]), e.port, e.addr);
      return;
    }
    e.lastAudio = now;
    const out = Buffer.allocUnsafe(OUT_HEADER + buf.length - IN_HEADER);
    out[0] = VERSION; out[1] = T_AUDIO_OUT; out[2] = e.sock.seat; // the seat as it is now (a promoted host is seat 0)
    out.writeUInt16BE(seq, 3);
    buf.copy(out, OUT_HEADER, IN_HEADER);
    for (const o of byRoom.get(e.code) ?? []) {
      if (o === e || o.addr === null) continue;
      stats.fwd++;
      socket.send(out, o.port, o.addr);
    }
  });
  socket.on('error', (err) => log(`voice socket error: ${err.message}`));

  function sweep() {
    const now = Date.now();
    for (const e of [...bySock.values()]) if (now - e.lastAudio > idleMs) release(e.sock, 'idle');
  }

  function start(listenPort = 0, host = '0.0.0.0') {
    return new Promise((res, rej) => {
      socket.once('error', rej);
      socket.bind(listenPort, host, () => {
        socket.off('error', rej);
        port = socket.address().port;
        timer = setInterval(sweep, sweepMs);
        timer.unref?.();
        log(`voice forwarder listening on udp ${host}:${port}`);
        res(port);
      });
    });
  }

  function stop() {
    clearInterval(timer);
    return new Promise((r) => socket.close(r));
  }

  return { handle, drop, start, stop, stats, slots: () => bySock.size, queued: () => queue.length, get port() { return port; } };
}
