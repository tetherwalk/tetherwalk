// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * Executable entry point of the relay: reads the environment, starts the TCP room relay and the UDP voice forwarder, and shuts down on SIGTERM/SIGINT.
 * Start: node server/index.mjs [port]   (or PORT=7777 HOST=0.0.0.0; the voice forwarder listens on UDP VOICE_PORT, default the same number; VOICE=off disables it).
 * Limits are all optional; 0 turns one off; the defaults are in LIMITS (server.mjs) and listed in server/README.md:
 *
 *   MAX_ROOMS_PER_IP, MAX_CONNS_PER_IP, MAX_MSG_PER_SEC, ROOM_IDLE_MIN (minutes), BAD_JOINS_MAX, BAD_JOINS_WINDOW_S, BAD_MESSAGES_MAX,
 *   MAX_ROOMS (open rooms, default 1000), MAX_SLOTS (voice seats, default 400), MAX_SLOTS_PER_IP (and by one address, 64), MAX_QUEUE_ITEMS and MAX_QUEUE_KB (unconfirmed deliveries per seat),
 *   MAX_BACKLOG_KB (bytes waiting on one socket), STATS_S (seconds between counters lines, default 60),
 *   NO_ROOM_S (a connection in no room, 60), CODE_LENGTH (4), MIN_PROTO, VIEW_KEY=required, MAINTENANCE=1 (also SIGUSR2), MAX_CONNS, MUTE_S, BAD_JOINS_MAX_LOCK_S, GUESS_GLOBAL_MAX,
 *   TLS_CERT + TLS_KEY + TLS_PORT, PLAIN_HOST (where the port without TLS listens, default HOST), HEALTH_PORT + HEALTH_HOST,
 *   MAX_LINE (bytes), IDLE_S (a silent connection), ROOM_TTL_H (a room nobody is connected to), EXEMPT_LOOPBACK=0 (count 127.0.0.1 too: behind a local proxy),
 *   ADMIN_SOCKET (a Unix socket for the operator: admin.mjs lists the rooms and closes one; off unless set)
 */
import { serveAdmin } from './admin.mjs';
import { createServer } from './server.mjs';
import { createVoiceForwarder } from './voice.mjs';
import { createTlsListener } from './tls.mjs';
import { createHealth } from './health.mjs';

const port = Number(process.argv[2] ?? process.env.PORT ?? 7777);
const host = process.env.HOST ?? '0.0.0.0';
// A client can cause lines (a room made, left, made...): past a burst of 60 and 5 a second they are counted, not written, or one
// connection would push everything else out of a log of limited size
const LOG_BURST = 60;
const LOG_PER_S = 5;
const write = (m) => console.log(new Date().toISOString(), m);
let logLeft = LOG_BURST;
let logAt = Date.now();
let unwritten = 0;
const log = (m) => {
  const now = Date.now();
  logLeft = Math.min(LOG_BURST, logLeft + (now - logAt) * LOG_PER_S / 1000);
  logAt = now;
  if (logLeft >= 1) { logLeft--; write(m); return; }
  if (!unwritten++) setTimeout(() => { write(`${unwritten} more lines not written`); unwritten = 0; }, 1000).unref();
};
const num = (name, scale = 1) => { const v = process.env[name]; return v === undefined || v === '' || !Number.isFinite(Number(v)) || Number(v) < 0 ? undefined : Number(v) * scale; };
const voice = process.env.VOICE === 'off' ? null : createVoiceForwarder({ log, maxSlots: num('MAX_SLOTS'), maxSlotsPerIp: num('MAX_SLOTS_PER_IP'), exemptLoopback: process.env.EXEMPT_LOOPBACK !== '0' });
if (voice) await voice.start(Number(process.env.VOICE_PORT ?? port), host);
const { server, onConnection, setMaintenance, status, saveState, loadState, persist, list, closeRoom } = createServer({
  log, voice, maxRooms: num('MAX_ROOMS'),
  codeLength: num('CODE_LENGTH') || undefined, minProto: num('MIN_PROTO'), requireViewKey: process.env.VIEW_KEY === 'required', maintenance: process.env.MAINTENANCE === '1',
  maxConns: num('MAX_CONNS'), muteMs: num('MUTE_S', 1000), badJoinsMaxLockMs: num('BAD_JOINS_MAX_LOCK_S', 1000), guessGlobalMax: num('GUESS_GLOBAL_MAX'),
  maxQueueItems: num('MAX_QUEUE_ITEMS'), maxQueueBytes: num('MAX_QUEUE_KB', 1024), maxBacklogBytes: num('MAX_BACKLOG_KB', 1024), maxTotalBytes: num('MAX_TOTAL_MB', 1024 * 1024), statsMs: num('STATS_S', 1000),
  maxRoomsPerIp: num('MAX_ROOMS_PER_IP'), maxConnsPerIp: num('MAX_CONNS_PER_IP'), maxMsgPerSec: num('MAX_MSG_PER_SEC'),
  roomIdleMs: num('ROOM_IDLE_MIN', 60_000), badJoinsMax: num('BAD_JOINS_MAX'), badJoinsWindowMs: num('BAD_JOINS_WINDOW_S', 1000), badMessagesMax: num('BAD_MESSAGES_MAX'),
  noRoomMs: num('NO_ROOM_S', 1000), maxLine: num('MAX_LINE'), idleMs: num('IDLE_S', 1000), roomTtlMs: num('ROOM_TTL_H', 3600_000),
  exemptLoopback: process.env.EXEMPT_LOOPBACK !== '0',
});
// Only with STATE_FILE set do the rooms survive a restart or a crash: they are read back now and the file follows them from here on
const stateFile = process.env.STATE_FILE || null;
if (stateFile) { loadState(stateFile); persist(stateFile); }
// TLS is off unless both files are named; it listens next to the plain port and shares its rooms
const { TLS_CERT: certFile, TLS_KEY: keyFile } = process.env;
if (!certFile !== !keyFile) throw new Error('TLS needs both TLS_CERT and TLS_KEY');
const secure = certFile ? createTlsListener({ onConnection, certFile, keyFile, log, exemptLoopback: process.env.EXEMPT_LOOPBACK !== '0' }) : null;
const tlsPort = Number(process.env.TLS_PORT ?? 7778);
// PLAIN_HOST=127.0.0.1 keeps the plain port to this machine, so that players can only come in over TLS
const plainHost = process.env.PLAIN_HOST || host;
server.listen(port, plainHost, () => console.log(`Room relay listening on ${plainHost}:${port}`));
secure?.listen(tlsPort, host, () => console.log(`TLS listener on ${host}:${tlsPort}`));

// Maintenance switch: `kill -USR2` (docker kill -s USR2) turns "no new rooms" on and off; the running rooms carry on
let maintenance = process.env.MAINTENANCE === '1';
process.on('SIGUSR2', () => setMaintenance((maintenance = !maintenance)));

// The operator's socket on this machine (admin.mjs: list the rooms, close one), off unless ADMIN_SOCKET names a path
if (process.env.ADMIN_SOCKET) serveAdmin({ list, closeRoom }, process.env.ADMIN_SOCKET, log).catch((e) => log(`no operator socket (${e.code ?? e.name})`));

// Counts for monitoring, off unless HEALTH_PORT is set; on the loopback address unless HEALTH_HOST says otherwise
const health = process.env.HEALTH_PORT ? createHealth(status) : null;
health?.listen(Number(process.env.HEALTH_PORT), process.env.HEALTH_HOST ?? '127.0.0.1');

// Graceful shutdown (docker stop sends SIGTERM; a Node process running as PID 1 ignores it without a handler and is killed after 10 s).
// Stop accepting, close the voice socket and every connection, then exit 0. The rooms are in memory and end here unless STATE_FILE is set; the clients reconnect.
const open = new Set();
const track = (sock) => { open.add(sock); sock.on('close', () => open.delete(sock)); };
server.on('connection', track);
secure?.on('connection', track);
let stopping = false;
const shutdown = (signal) => {
  if (stopping) return;
  stopping = true;
  log(`${signal}: shutting down`);
  // before any socket goes: what is saved is the rooms with their players in them
  if (stateFile) {
    try { saveState(stateFile); } catch (e) { log(`the rooms could not be saved (${e.code ?? e.name})`); }
  }
  setTimeout(() => process.exit(0), 3000).unref();
  server.close();
  secure?.close();
  health?.close();
  for (const s of open) s.destroy();
  Promise.resolve(voice?.stop?.()).catch(() => {}).finally(() => process.exit(0));
};
process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
