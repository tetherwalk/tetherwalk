// SPDX-License-Identifier: GPL-3.0-or-later

// The portal's TLS bridge (portal/project/online_bridge.gd) in headless Godot (check_online_bridge.gd), against the REAL relay
// (server/index.mjs) behind a tls.createServer front, and against servers it has to refuse. The test certificates are made here,
// with openssl, in a temporary folder that is removed afterwards: no key is stored. Needs Godot and openssl 3.4 or later.
//   flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/online-bridge.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import tls from 'node:tls';
import { createHash } from 'node:crypto';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, freePort } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const BULK = 8 * 1024 * 1024;
const SINK = 6 * BULK; // _pattern(BULK) SINK_PARTS times

const sslHelp = spawnSync('openssl', ['x509', '-help'], { encoding: 'utf8' });
const skip = !existsSync(GODOT) ? 'no Godot' : /-not_before/.test(`${sslHelp.stdout}${sslHelp.stderr}`) ? false : 'no openssl 3.4 or later';

function openssl(cwd, ...args) {
  const r = spawnSync('openssl', args, { cwd, encoding: 'utf8' });
  assert.equal(r.status, 0, r.stderr);
}

// A test authority ("ca") and one nobody trusts ("rogue"), and the server certificates they sign
function certificates(dir) {
  const authority = (name) => openssl(dir, 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', `${name}.key`, '-out', `${name}.pem`, '-days', '2',
    '-subj', `/CN=bridge check ${name}`, '-addext', 'basicConstraints=critical,CA:TRUE', '-addext', 'keyUsage=critical,keyCertSign');
  authority('ca');
  authority('rogue');
  const leaf = (name, san, signer, dates = ['-days', '2']) => {
    openssl(dir, 'req', '-newkey', 'rsa:2048', '-nodes', '-keyout', `${name}.key`, '-out', `${name}.csr`, '-subj', `/CN=${san}`);
    writeFileSync(join(dir, `${name}.ext`), `subjectAltName=DNS:${san}\nbasicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\n`);
    openssl(dir, 'x509', '-req', '-in', `${name}.csr`, '-CA', `${signer}.pem`, '-CAkey', `${signer}.key`, '-CAcreateserial', '-extfile', `${name}.ext`, '-out', `${name}.pem`, ...dates);
  };
  leaf('good', 'localhost', 'ca');
  leaf('wrongname', 'other.test', 'ca');
  leaf('untrusted', 'localhost', 'rogue');
  leaf('expired', 'localhost', 'ca', ['-not_before', '20200101000000Z', '-not_after', '20200102000000Z']);
  return (name) => ({ key: readFileSync(join(dir, `${name}.key`)), cert: readFileSync(join(dir, `${name}.pem`)) });
}

// Same bytes as _pattern() of the check
function pattern(size) {
  const b = Buffer.alloc(size);
  for (let i = 0; i < size; i++) b[i] = (i * 31 + (i >> 8)) & 255;
  return b;
}

const sockets = new Set();
const servers = [];

function listen(server) {
  server.on('connection', (s) => { sockets.add(s); s.on('close', () => sockets.delete(s)); });
  server.on('tlsClientError', () => {});
  servers.push(server);
  return new Promise((ok) => server.listen(0, '127.0.0.1', () => ok(server.address().port)));
}

const quiet = (s) => s.on('error', () => s.destroy());

async function startRelay() {
  const port = freePort();
  const child = spawn(process.execPath, [join(ROOT, 'server', 'index.mjs'), String(port)], { env: { ...process.env, VOICE: 'off', HOST: '127.0.0.1' }, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  await new Promise((ok, bad) => {
    const t = setTimeout(() => bad(new Error('relay did not start')), 10000);
    child.stdout.on('data', (d) => { if (String(d).includes('listening')) { clearTimeout(t); ok(); } });
    child.on('exit', (c) => bad(new Error(`relay exited ${c}`)));
  });
  return { port, child };
}

test('the TLS bridge: rooms through the real relay, bursts, backpressure, refusals and delay (check_online_bridge.gd)', { skip, timeout: 400000 }, async () => {
  const dir = mkdtempSync(join(tmpdir(), 'bridge-check-'));
  const scratch = scratchEnv('bridge');
  const relay = await startRelay();
  let godot;
  try {
    const cert = certificates(dir);
    const state = { leaked: 0, counted: 0, held: false, holding: [] };

    // the relay's front: what a TLS-terminating proxy does in production
    const front = tls.createServer(cert('good'), (s) => {
      const u = net.connect(relay.port, '127.0.0.1');
      quiet(s); quiet(u);
      s.setNoDelay(true); u.setNoDelay(true);
      s.pipe(u); u.pipe(s);
      s.on('close', () => u.destroy());
      u.on('close', () => s.destroy());
    });
    const frontSockets = new Set();
    front.on('connection', (s) => frontSockets.add(s));
    const echo = tls.createServer(cert('good'), (s) => { quiet(s); s.setNoDelay(true); s.pipe(s); });
    const flood = tls.createServer(cert('good'), (s) => { quiet(s); s.end(pattern(BULK)); });
    // takes SINK bytes (not while "held") and answers with their SHA-256
    const sink = tls.createServer(cert('good'), (s) => {
      quiet(s);
      const hash = createHash('sha256');
      let n = 0;
      s.on('data', (d) => { hash.update(d); n += d.length; if (n === SINK) s.write(`${hash.digest('hex')}\n`); });
      if (state.held) { s.pause(); state.holding.push(s); }
    });
    const count = tls.createServer(cert('good'), (s) => { quiet(s); s.on('data', (d) => { state.counted += d.length; }); });
    const refused = (name) => tls.createServer(cert(name), (s) => { quiet(s); s.on('data', (d) => { state.leaked += d.length; }); });
    const plain = net.createServer((s) => { quiet(s); s.end('{"t":"not tls"}\n'); });
    const silent = net.createServer((s) => quiet(s));
    const plainEcho = net.createServer((s) => { quiet(s); s.setNoDelay(true); s.pipe(s); });
    const control = net.createServer((s) => {
      quiet(s);
      s.on('data', (d) => {
        const cmd = String(d).trim();
        let answer = 'ok';
        if (cmd === 'hold') state.held = true;
        else if (cmd === 'release') { state.held = false; for (const h of state.holding.splice(0)) h.resume(); }
        else if (cmd === 'reset') state.counted = state.leaked = 0;
        else if (cmd === 'count') answer = String(state.counted);
        else if (cmd === 'leaked') answer = String(state.leaked);
        else if (cmd === 'kill') { relay.child.kill('SIGKILL'); front.close(); for (const f of frontSockets) f.destroy(); }
        s.end(`${answer}\n`);
      });
    });

    const ports = {
      relay: await listen(front), echo: await listen(echo), flood: await listen(flood), sink: await listen(sink), count: await listen(count),
      wrongname: await listen(refused('wrongname')), untrusted: await listen(refused('untrusted')), expired: await listen(refused('expired')),
      plain: await listen(plain), silent: await listen(silent), plainecho: await listen(plainEcho), control: await listen(control), dead: freePort(),
    };

    if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
    const args = ['--headless', '--path', PROJECT, '--script', 'res://tests/check_online_bridge.gd', '--', `--ca=${join(dir, 'ca.pem')}`,
      ...Object.entries(ports).map(([k, v]) => `--${k}=${v}`)];
    let text = '';
    const status = await new Promise((ok) => {
      godot = spawn(GODOT, args, { env: scratch.env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
      godot.stdout.on('data', (d) => { text += d; });
      godot.stderr.on('data', (d) => { text += d; });
      const t = setTimeout(() => godot.kill('SIGKILL'), 300000);
      godot.on('exit', (code) => { clearTimeout(t); ok(code); });
    });

    const lines = text.split('\n').filter((l) => l.startsWith('OB '));
    console.log(lines.join('\n'));
    assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-3000));
    assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-3000));
    for (const row of ['parse', 'loopback_only', 'no_switch_off', 'room', 'view_besides', 'relay_burst', 'bulk', 'two_at_once', 'slow_reader', 'server_half_close',
      'slow_server', 'slow_server_intact', 'local_half_close', 'local_half_close_delivers', 'wrong_name', 'untrusted', 'expired', 'system_roots', 'not_tls',
      'handshake_timeout', 'name_not_resolved', 'nobody_listens', 'refused_servers_got_nothing', 'delay_1', 'delay_16', 'server_killed', 'after_the_kill']) {
      assert.ok(lines.some((l) => l.startsWith(`OB ${row}=PASS`)), `row ${row} passed\n${text.slice(-3000)}`);
    }
    assert.equal(status, 0, text.slice(-3000));
  } finally {
    godot?.kill('SIGKILL');
    relay.child.kill('SIGKILL');
    for (const s of sockets) s.destroy();
    for (const s of servers) if (s.listening) s.close();
    scratch.cleanup();
    rmSync(dir, { recursive: true, force: true });
  }
});
