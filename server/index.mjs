// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * Executable entry point of the relay: reads the environment, starts the TCP room relay and the UDP voice forwarder, and shuts down on SIGTERM/SIGINT.
 * Start: node server/index.mjs [port]   (or PORT=7777 HOST=0.0.0.0; the voice forwarder listens on UDP VOICE_PORT, default the same number; VOICE=off disables it).
 * Limits are all optional; 0 turns one off; the defaults are in LIMITS (server.mjs) and listed in server/README.md:
 *
 *   MAX_ROOMS_PER_IP, MAX_CONNS_PER_IP, MAX_MSG_PER_SEC, ROOM_IDLE_MIN (minutes), BAD_JOINS_MAX, BAD_JOINS_WINDOW_S, BAD_MESSAGES_MAX,
 *   MAX_ROOMS (open rooms, default 1000), MAX_SLOTS (voice seats, default 400), MAX_QUEUE_ITEMS and MAX_QUEUE_KB (unconfirmed deliveries per seat),
 *   MAX_BACKLOG_KB (bytes waiting on one socket), STATS_S (seconds between counters lines, default 60),
 *   MAX_LINE (bytes), IDLE_S (a silent connection), ROOM_TTL_H (a room nobody is connected to), EXEMPT_LOOPBACK=0 (count 127.0.0.1 too: behind a local proxy)
 */
import { createServer } from './server.mjs';
import { createVoiceForwarder } from './voice.mjs';

const port = Number(process.argv[2] ?? process.env.PORT ?? 7777);
const host = process.env.HOST ?? '0.0.0.0';
const log = (m) => console.log(new Date().toISOString(), m);
const num = (name, scale = 1) => { const v = process.env[name]; return v === undefined || v === '' || !Number.isFinite(Number(v)) || Number(v) < 0 ? undefined : Number(v) * scale; };
const voice = process.env.VOICE === 'off' ? null : createVoiceForwarder({ log, maxSlots: num('MAX_SLOTS') });
if (voice) await voice.start(Number(process.env.VOICE_PORT ?? port), host);
const { server } = createServer({
  log, voice, maxRooms: num('MAX_ROOMS'),
  maxQueueItems: num('MAX_QUEUE_ITEMS'), maxQueueBytes: num('MAX_QUEUE_KB', 1024), maxBacklogBytes: num('MAX_BACKLOG_KB', 1024), statsMs: num('STATS_S', 1000),
  maxRoomsPerIp: num('MAX_ROOMS_PER_IP'), maxConnsPerIp: num('MAX_CONNS_PER_IP'), maxMsgPerSec: num('MAX_MSG_PER_SEC'),
  roomIdleMs: num('ROOM_IDLE_MIN', 60_000), badJoinsMax: num('BAD_JOINS_MAX'), badJoinsWindowMs: num('BAD_JOINS_WINDOW_S', 1000), badMessagesMax: num('BAD_MESSAGES_MAX'),
  maxLine: num('MAX_LINE'), idleMs: num('IDLE_S', 1000), roomTtlMs: num('ROOM_TTL_H', 3600_000),
  exemptLoopback: process.env.EXEMPT_LOOPBACK !== '0',
});
server.listen(port, host, () => console.log(`Room relay listening on ${host}:${port}`));

// Graceful shutdown (docker stop sends SIGTERM; a Node process running as PID 1 ignores it without a handler and is killed after 10 s).
// Stop accepting, close the voice socket and every connection, then exit 0. The rooms are in memory and end here; the clients reconnect.
const open = new Set();
server.on('connection', (sock) => { open.add(sock); sock.on('close', () => open.delete(sock)); });
let stopping = false;
const shutdown = (signal) => {
  if (stopping) return;
  stopping = true;
  log(`${signal}: shutting down`);
  setTimeout(() => process.exit(0), 3000).unref();
  server.close();
  for (const s of open) s.destroy();
  Promise.resolve(voice?.stop?.()).catch(() => {}).finally(() => process.exit(0));
};
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
