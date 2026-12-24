// SPDX-License-Identifier: GPL-3.0-or-later

/**
 * Optional TLS listener in front of the same relay (node:tls only): the protocol inside is the plain one, and TLS and plain players
 * meet in the same rooms. The certificate and key files are read at start and again when they change (a renewal needs no restart).
 */
import tls from 'node:tls';
import { readFileSync, watchFile, unwatchFile } from 'node:fs';
import { addressKey } from './server.mjs';

const HANDSHAKE_MS = 10_000; // a connection that has not finished its handshake by then is dropped
const MAX_PENDING_PER_ADDRESS = 30; // handshakes in progress one address may hold (the relay's own limits start after the handshake)

const HANDSHAKE_BURST = 60; // handshakes one address may start at once,
const HANDSHAKES_PER_S = 10; // and a second from then on: each costs the relay about a millisecond

/**
 * @param {object} opts
 * @param {(sock: import('node:net').Socket) => void} opts.onConnection the relay's connection handler (createServer().onConnection).
 * @param {string} opts.certFile PEM certificate chain.
 * @param {string} opts.keyFile PEM private key.
 * @param {(line: string) => void} [opts.log]
 * @param {number} [opts.watchMs] how often the two files are looked at.
 * @returns {import('node:tls').Server} not listening yet; throws if the files cannot be read or do not match.
 */
export function createTlsListener({ onConnection, certFile, keyFile, log = () => {}, watchMs = 5000, handshakeMs = HANDSHAKE_MS, maxPending = MAX_PENDING_PER_ADDRESS, exemptLoopback = true }) {
  const load = () => ({ cert: readFileSync(certFile), key: readFileSync(keyFile), minVersion: 'TLSv1.2' });
  const server = tls.createServer({ ...load(), handshakeTimeout: handshakeMs }, onConnection);
  const pending = new Map(); // address -> handshakes in progress
  const release = (ip, sock) => {
    if (!sock.pendingSlot) return;
    sock.pendingSlot = false;
    const left = (pending.get(ip) ?? 1) - 1;
    if (left > 0) pending.set(ip, left); else pending.delete(ip);
  };
  const budget = new Map(); // address -> [handshakes it may still start, when that was counted]
  const mayStart = (ip) => {
    const now = Date.now();
    if (budget.size > 10_000) budget.clear();
    const [left, at] = budget.get(ip) ?? [HANDSHAKE_BURST, now];
    const have = Math.min(HANDSHAKE_BURST, left + (now - at) * HANDSHAKES_PER_S / 1000);
    budget.set(ip, [have >= 1 ? have - 1 : have, now]);
    return have >= 1;
  };
  server.on('connection', (raw) => {
    const ip = addressKey(raw.remoteAddress);
    const n = pending.get(ip) ?? 0;
    if (!(exemptLoopback && (ip.startsWith('127.') || ip === '::1')) && (n >= maxPending || !mayStart(ip))) { raw.destroy(); return; }
    pending.set(ip, n + 1);
    raw.pendingSlot = true;
    raw.once('close', () => release(ip, raw));
  });
  // the TLS socket of a finished handshake wraps its raw one
  server.prependListener('secureConnection', (s) => { if (s._parent) release(addressKey(s.remoteAddress), s._parent); });
  server.on('tlsClientError', (_e, sock) => sock.destroy());
  // A renewed certificate replaces the files: read them again. Files caught half written (or a key that does not match yet) keep the
  // old certificate, and the next change is tried again.
  const reload = () => {
    try { server.setSecureContext(load()); log('TLS certificate reloaded'); } catch (e) { log(`TLS certificate not reloaded: ${e.code ?? e.message}`); }
  };
  for (const f of [certFile, keyFile]) watchFile(f, { interval: watchMs }, (now, before) => { if (now.mtimeMs !== before.mtimeMs || now.ino !== before.ino) reload(); });
  server.on('close', () => { for (const f of [certFile, keyFile]) unwatchFile(f); });
  return server;
}
