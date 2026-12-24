// SPDX-License-Identifier: GPL-3.0-or-later

// The TLS listener, with throwaway certificates made by openssl for this run (no key is kept in the repository).
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import tls from 'node:tls';
import { execFileSync, spawn } from 'node:child_process';
import { mkdtempSync, rmSync, renameSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createServer } from './server.mjs';
import { createTlsListener } from './tls.mjs';

let openssl = true;
try { execFileSync('openssl', ['version'], { stdio: 'ignore' }); } catch { openssl = false; }

function certificate(dir, name) {
  const cert = join(dir, `${name}.crt`);
  const key = join(dir, `${name}.key`);
  execFileSync('openssl', ['req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes', '-days', '1',
    '-subj', `/CN=${name}`, '-addext', 'subjectAltName=DNS:localhost,IP:127.0.0.1', '-keyout', key, '-out', cert], { stdio: 'ignore' });
  return { cert, key };
}

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });
const listen = (s) => new Promise((ok) => { s.listen(0, '127.0.0.1', () => ok(s.address().port)); });

// a client that keeps what it receives; next() takes the oldest message
function client(sock) {
  const got = [];
  let rest = '';
  sock.setEncoding('utf8');
  sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
  sock.on('error', () => {});
  return {
    sock,
    say: (m) => sock.write(`${JSON.stringify(m)}\n`),
    async next() { for (let i = 0; i < 3000 && !got.length; i++) await wait(10); return got.shift(); },
  };
}

test('TLS listener: same protocol, same rooms as plain TCP, and a changed certificate is picked up', { skip: !openssl && 'openssl is not installed' }, async () => {
  const dir = mkdtempSync(join(tmpdir(), 'relay-tls-'));
  const first = certificate(dir, 'first');
  const { server, onConnection, rooms } = createServer();
  const secure = createTlsListener({ onConnection, certFile: first.cert, keyFile: first.key, watchMs: 50 });
  const port = await listen(server);
  const tlsPort = await listen(secure);
  const dial = async () => {
    const s = tls.connect({ port: tlsPort, host: '127.0.0.1', servername: 'localhost', rejectUnauthorized: false });
    await new Promise((ok, no) => { s.once('secureConnect', ok); s.once('error', no); });
    return s;
  };
  const socks = [];
  try {
    const hostSock = await dial();
    assert.equal(hostSock.getPeerCertificate().subject.CN, 'first');
    const host = client(hostSock);
    const guest = client(net.connect(port, '127.0.0.1'));
    socks.push(host.sock, guest.sock);
    host.say({ t: 'create' });
    const { room } = await host.next();
    guest.say({ t: 'join', room });
    assert.equal((await guest.next()).t, 'joined');
    assert.equal((await host.next()).t, 'peer_joined');
    guest.say({ t: 'pos', x: 1 });
    assert.deepEqual(await host.next(), { t: 'pos', x: 1 });
    assert.equal(rooms.size, 1);

    // renewal: the files are replaced
    const second = certificate(dir, 'second');
    renameSync(second.cert, first.cert);
    renameSync(second.key, first.key);
    let cn = '';
    for (let i = 0; i < 100 && cn !== 'second'; i++) {
      await wait(50);
      const s = await dial();
      cn = s.getPeerCertificate().subject.CN;
      s.destroy();
    }
    assert.equal(cn, 'second');
    host.say({ t: 'ping' }); // the connection made before the renewal carries on
    assert.equal((await host.next()).t, 'pong');
  } finally {
    socks.forEach((s) => s.destroy());
    server.close();
    secure.close();
    rmSync(dir, { recursive: true, force: true });
  }
});

test('TLS listener: a connection that never does the handshake is dropped', { skip: !openssl && 'openssl is not installed' }, async () => {
  const dir = mkdtempSync(join(tmpdir(), 'relay-tls-'));
  const c = certificate(dir, 'only');
  const until = async (f) => { for (let i = 0; i < 3000 && !f(); i++) await wait(10); };
  try {
    // "at once" can only be told apart from the handshake limit while that limit has not run out: a machine too busy for 200 ms
    // is given the same scene again with a longer limit
    for (let handshakeMs = 200; ; handshakeMs *= 4) {
      const { onConnection } = createServer();
      const secure = createTlsListener({ onConnection, certFile: c.cert, keyFile: c.key, handshakeMs, maxPending: 2, exemptLoopback: false });
      const port = await listen(secure);
      const open = [];
      try {
        const closed = [];
        const began = Date.now();
        for (let i = 0; i < 3; i++) {
          const s = net.connect(port, '127.0.0.1');
          s.on('error', () => {});
          s.on('close', () => closed.push(i));
          s.resume();
          open.push(s);
          await new Promise((ok) => { s.once('connect', ok); });
        }
        await until(() => closed.length);
        if (Date.now() - began >= handshakeMs && handshakeMs < 10_000) continue;
        assert.deepEqual(closed, [2], 'past the pending cap the newcomer is dropped at once');
        await until(() => closed.length === 3);
        assert.equal(closed.length, 3, 'the silent ones go at the handshake timeout');
        return;
      } finally {
        open.forEach((s) => s.destroy());
        secure.close();
      }
    }
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('EXEMPT_LOOPBACK=0: the running relay limits loopback on the plain and the TLS listener', { skip: !openssl && 'openssl is not installed' }, async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'relay-tls-'));
  const c = certificate(dir, 'only');
  const free = () => new Promise((ok) => { const s = net.createServer().listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => ok(port)); }); });
  const [port, tlsPort] = [await free(), await free()];
  const socks = [];
  const env = { ...process.env, HOST: '127.0.0.1', VOICE: 'off', TLS_CERT: c.cert, TLS_KEY: c.key, TLS_PORT: String(tlsPort), EXEMPT_LOOPBACK: '0', MAX_ROOMS_PER_IP: '1' };
  const p = spawn(process.execPath, [fileURLToPath(new URL('./index.mjs', import.meta.url)), String(port)], { env, stdio: ['ignore', 'pipe', 'inherit'] });
  t.after(() => { socks.forEach((s) => s.destroy()); p.kill('SIGKILL'); rmSync(dir, { recursive: true, force: true }); });
  let out = '';
  await new Promise((ok, no) => { p.stdout.on('data', (d) => { out += d; if (/TLS listener on/.test(out) && /relay listening/.test(out)) ok(); }); p.on('exit', () => no(new Error(out))); });
  const open = async (sock, event) => { socks.push(sock); const cl = client(sock); await new Promise((ok, no) => { sock.once(event, ok); sock.once('error', no); }); return cl; };
  const plain = () => open(net.connect(port, '127.0.0.1'), 'connect');
  const secure = () => open(tls.connect({ port: tlsPort, host: '127.0.0.1', servername: 'localhost', rejectUnauthorized: false }), 'secureConnect');
  const first = await plain();
  first.say({ t: 'create' });
  assert.equal((await first.next()).t, 'joined');
  for (const dial of [plain, secure]) {
    const more = await dial();
    more.say({ t: 'create' });
    assert.equal((await more.next()).code, 'too_many_rooms');
  }
});

test('PLAIN_HOST: the port without TLS stays on this machine while the TLS one listens on HOST', { skip: (process.platform !== 'linux' && 'needs a second loopback address') || (!openssl && 'openssl is not installed') }, async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'relay-tls-'));
  const c = certificate(dir, 'only');
  const free = () => new Promise((ok) => { const s = net.createServer().listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => ok(port)); }); });
  const [port, tlsPort] = [await free(), await free()];
  const env = { ...process.env, HOST: '0.0.0.0', PLAIN_HOST: '127.0.0.1', VOICE: 'off', TLS_CERT: c.cert, TLS_KEY: c.key, TLS_PORT: String(tlsPort) };
  const p = spawn(process.execPath, [fileURLToPath(new URL('./index.mjs', import.meta.url)), String(port)], { env, stdio: ['ignore', 'pipe', 'inherit'] });
  t.after(() => { p.kill('SIGKILL'); rmSync(dir, { recursive: true, force: true }); });
  let out = '';
  await new Promise((ok, no) => { p.stdout.on('data', (d) => { out += d; if (/TLS listener on/.test(out) && /relay listening/.test(out)) ok(); }); p.on('exit', () => no(new Error(out))); });
  const reach = (to, host) => new Promise((ok) => { const s = net.connect(to, host); s.once('connect', () => { s.destroy(); ok(true); }); s.once('error', () => ok(false)); });
  assert.deepEqual([await reach(port, '127.0.0.1'), await reach(port, '127.0.0.2'), await reach(tlsPort, '127.0.0.2')], [true, false, true]);
});
