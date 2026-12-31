// SPDX-License-Identifier: GPL-3.0-or-later

// What a hostile client, a former partner or a malformed state can do to a relay. Each test is the attack, small, against a relay
// of its own on loopback. Run against both relays, the public one and the one inside the app (relay.gd, "Local" games):
//   node --test server/abuse.test.mjs        COOP_RELAY=godot GODOT=<godot> node --test server/abuse.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import dgram from 'node:dgram';
import net from 'node:net';
import tls from 'node:tls';
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createServer } from './server.mjs';
import { createTlsListener } from './tls.mjs';
import { createVoiceForwarder, IN_HEADER, T_AUDIO, T_AUDIO_OUT, T_HELLO, T_HELLO_ACK, VERSION } from './voice.mjs';

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });
async function until(ok, ms = 3000) { for (const end = Date.now() + ms; Date.now() < end; await wait(10)) if (ok()) return true; return ok(); }
const folder = (t) => { const d = mkdtempSync(join(tmpdir(), 'relay-abuse-')); t.after(() => rmSync(d, { recursive: true, force: true })); return d; };

const GODOT_RELAY = process.env.COOP_RELAY === 'godot';
const nodeOnly = (why) => ({ skip: GODOT_RELAY && `Node only: ${why}` });
const godotOnly = { skip: !GODOT_RELAY && 'the relay inside the app only (COOP_RELAY=godot)' };

// The app's relay in a headless Godot. Its clients here stand for other devices (--loopback-is-remote), so every limit applies to them.
// `secret` makes it a Local game's relay with a room waiting, and tells the room's code and secret.
async function godotRelay(t, { secret, ...limits } = {}) {
  const args = ['--headless', '--path', fileURLToPath(new URL('../portal/project', import.meta.url)), '--script', 'res://relay_main.gd',
    '--', '--port', '0', '--bind', '127.0.0.1', '--loopback-is-remote', ...(secret ? ['--single-room', '--reserve'] : [])];
  for (const [k, v] of Object.entries(limits)) args.push(`--${k.replace(/[A-Z]/g, (x) => `-${x.toLowerCase()}`)}`, String(v));
  const p = spawn(process.env.GODOT ?? 'godot', args);
  t.after(() => p.kill('SIGKILL'));
  let out = '';
  p.stdout.on('data', (d) => { out += d; });
  p.stderr.on('data', (d) => { out += d; });
  const said = () => /^Room relay listening on .*:(\d+)$/m.exec(out);
  assert.ok(await until(said, 30_000), `the Godot relay did not start:\n${out}`);
  const [, room, key] = /^reserved (\w+) (\w+)$/m.exec(out) ?? [];
  return { port: Number(said()[1]), room, key, process: p, output: () => out };
}

async function relay(t, opts = {}) {
  const lines = [];
  const open = [];
  t.after(() => { for (const c of open) c.sock.destroy(); }); // before the relay is closed
  let relayed;
  if (GODOT_RELAY) {
    const { requireViewKey, ...limits } = opts; // it takes a view without a secret only from the device and those who joined with the room's
    relayed = await godotRelay(t, limits);
  } else {
    relayed = createServer({ statsMs: 0, exemptLoopback: false, log: (l) => lines.push(l), ...opts });
    await new Promise((r) => { relayed.server.listen(0, '127.0.0.1', r); });
    t.after(() => { for (const c of open) c.sock.destroy(); relayed.server.close(); });
  }
  const port = relayed.port ?? relayed.server.address().port;
  const client = async (from = '127.0.0.1') => {
    const sock = net.connect({ port, host: '127.0.0.1', localAddress: from });
    const c = { sock, got: [], closed: false, say: (m) => sock.write(`${typeof m === 'string' ? m : JSON.stringify(m)}\n`) };
    let rest = '';
    sock.setEncoding('utf8');
    sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); c.got.push(...p.map((l) => JSON.parse(l))); });
    sock.on('error', () => {});
    sock.on('close', () => { c.closed = true; });
    // the next message of a type; null when it does not come
    c.next = async (type, ms = 3000) => {
      const at = () => c.got.findIndex((m) => !type || m.t === type);
      return (await until(() => at() >= 0, ms)) ? c.got.splice(at(), 1)[0] : null;
    };
    open.push(c);
    await new Promise((r) => { sock.once('connect', r); });
    return c;
  };
  const pair = async (from) => {
    const [a, b] = [await client(from), await client(from)];
    a.say({ t: 'create', v: 4 });
    const host = await a.next('joined');
    b.say({ t: 'join', room: host.room, v: 4 });
    return { a, b, room: host.room, hostKey: host.vk, guestKey: (await b.next('joined')).vk };
  };
  return { ...relayed, port, lines, client, pair };
}

// ---- voice

const packet = (type, token, size = 2) => Buffer.concat([Buffer.from([VERSION, type]), Buffer.from(token, 'hex'), Buffer.alloc(size)]);

// The app's relay forwards voice itself, and only in a Local game, between seats of different devices
async function godotVoice(t) {
  const r = await relay(t, { secret: true });
  const pair = async () => {
    const seats = [await r.client(), await r.client()];
    for (const [seat, c] of seats.entries()) { c.say({ t: 'join', room: `${r.room}~${r.key}`, seat, v: 4 }); assert.ok(await c.next('joined')); }
    return { a: seats[0], b: seats[1] };
  };
  return { relay: { ...r, pair } }; // no port of its own: each token comes with it
}

async function withVoice(t, opts = {}) {
  if (GODOT_RELAY) return godotVoice(t);
  // the forwarder's own socket, to hand it packets whose source address a test cannot send from
  let inner;
  const make = dgram.createSocket;
  dgram.createSocket = (...a) => { inner = make(...a); return inner; };
  const lines = [];
  const voice = createVoiceForwarder({ exemptLoopback: false, log: (l) => lines.push(l), ...opts });
  dgram.createSocket = make;
  const port = await voice.start(0, '127.0.0.1');
  t.after(() => voice.stop());
  return { voice, port, lines, inner, relay: await relay(t, { voice }) };
}

test('voice: a packet from port 0 does not stop the relay', nodeOnly('a test cannot send from port 0'), async (t) => {
  const { voice, inner, relay: r } = await withVoice(t);
  const { a } = await r.pair();
  a.say({ t: 'voice' });
  const { token } = await a.next('voice');
  assert.doesNotThrow(() => inner.emit('message', packet(T_HELLO, token), { address: '127.0.0.1', port: 0 }));
  assert.equal(voice.stats.hello, 0);
});

test('voice: asking for new tokens brings no new burst', async (t) => {
  const v = await withVoice(t);
  const { relay: r } = v;
  const { a, b } = await r.pair();
  const [from, to] = [dgram.createSocket('udp4'), dgram.createSocket('udp4')];
  t.after(() => { from.close(); to.close(); });
  let heard = 0;
  to.on('message', (m) => { if (m[1] === T_AUDIO_OUT) heard++; });
  b.say({ t: 'voice' });
  const first = await b.next('voice');
  const port = v.port ?? first.port;
  // hello, and again with the number the online forwarder asks back (the app's own relay asks for none)
  const hello = (u, token) => new Promise((ok) => {
    const on = (m) => {
      if (m[1] !== T_HELLO_ACK) return;
      if (m.length > 5) { u.send(Buffer.concat([packet(T_HELLO, token), m.subarray(5)]), port, '127.0.0.1'); return; }
      u.off('message', on);
      ok();
    };
    u.on('message', on);
    u.send(packet(T_HELLO, token), port, '127.0.0.1');
  });
  await hello(to, first.token);
  const start = Date.now();
  for (let i = 0; i < 20; i++) {
    a.say(i % 2 ? { t: 'voice' } : '{"t":"voice","off":true}\n{"t":"voice"}');
    let m;
    do m = await a.next('voice'); while (!m.token);
    await Promise.race([hello(from, m.token), wait(100)]); // the cap may shed the hello too
    for (let k = 0; k < 25; k++) from.send(packet(T_AUDIO, m.token), port, '127.0.0.1');
    await wait(10);
  }
  await wait(100);
  const allowed = 25 + 60 * (Date.now() - start) / 1000;
  assert.ok(heard > 0 && heard <= allowed + 5, `${heard} packets reached the partner, the cap allows ${Math.round(allowed)}`);
});

test('voice: one address cannot take every seat, and who waits behind it goes first', nodeOnly('no pool of voice seats in the app: one for each seat of a room'), async (t) => {
  const { voice, relay: r } = await withVoice(t, { maxSlots: 6, maxSlotsPerIp: 4 });
  const greedy = [];
  for (let i = 0; i < 6; i++) { const c = await r.client('127.0.0.2'); c.say({ t: 'create' }); await c.next('joined'); c.say({ t: 'voice' }); greedy.push([c, await c.next('voice')]); }
  assert.deepEqual(greedy.map(([, m]) => !!m.token), [true, true, true, true, false, false]);
  const { a, b } = await r.pair('127.0.0.3');
  for (const c of [a, b]) { c.say({ t: 'voice' }); assert.ok((await c.next('voice')).token, 'an honest player gets a seat'); }
  // the server is full; a seat of the honest pair goes to whoever may have it, not to the greedy address
  const { a: late } = await r.pair('127.0.0.4');
  late.say({ t: 'voice' });
  assert.equal((await late.next('voice')).queued, 3);
  b.say({ t: 'voice', off: true });
  assert.ok(await until(() => late.got.some((m) => m.t === 'voice' && m.token)), 'the one behind is served');
  assert.equal(voice.queued(), 2);
  // and a seat the address gives back is its own to use again
  greedy[0][0].say({ t: 'voice', off: true });
  assert.ok(await until(() => greedy[4][0].got.some((m) => m.token)));
});

test('voice: the places in the queue are not told to everybody at each change', nodeOnly('no voice queue in the app'), async (t) => {
  const { relay: r } = await withVoice(t, { maxSlots: 2, maxSlotsPerIp: 0 });
  const all = [];
  for (let i = 0; i < 12; i++) { const c = await r.client(); c.say({ t: 'create' }); await c.next('joined'); c.say({ t: 'voice' }); await c.next('voice'); all.push(c); }
  let sent = 0;
  for (let i = 0; i < 20; i++) { for (const c of all) { c.say('{"t":"voice","off":true}\n{"t":"voice"}'); sent += 2; } await wait(10); }
  await wait(300);
  const got = all.reduce((n, c) => n + c.got.length, 0);
  assert.ok(got < sent * 2, `${sent} messages made the relay send ${got}`);
});

test('voice: a socket error is logged without the address, and not once per packet', nodeOnly('the app relay logs no socket error'), async (t) => {
  const { inner, lines } = await withVoice(t);
  for (let i = 0; i < 50; i++) inner.emit('error', Object.assign(new Error('send EPERM 203.0.113.7:4000'), { code: 'EPERM' }));
  const said = lines.filter((l) => l.includes('error'));
  assert.equal(said.length, 1);
  assert.doesNotMatch(said[0], /203\.0\.113/);
});

// ---- the executable

test('log: a client that creates and leaves without pause cannot fill it', nodeOnly('the app gives its relay no log'), async (t) => {
  const port = 20000 + Math.floor(Math.random() * 10000);
  const p = spawn(process.execPath, [fileURLToPath(new URL('./index.mjs', import.meta.url))], { env: { ...process.env, PORT: port, HOST: '127.0.0.1', VOICE: 'off' } });
  t.after(() => p.kill('SIGKILL'));
  let out = '';
  p.stdout.on('data', (d) => { out += d; });
  assert.ok(await until(() => out.includes('listening'), 10_000));
  const sock = net.connect(port, '127.0.0.1');
  t.after(() => sock.destroy());
  sock.on('error', () => {});
  sock.resume();
  sock.write('{"t":"create"}\n{"t":"leave"}\n'.repeat(390));
  await wait(2500);
  const lines = out.split('\n').length;
  assert.ok(lines < 150, `${lines} lines`);
  assert.match(out, /\d+ more lines not written/);
});

// ---- relay.sh, with a stand-in for docker. It runs as root on a server, over folders another user may own

const script = fileURLToPath(new URL('./deploy/relay.sh', import.meta.url));
let shell = process.platform === 'linux';
try { execFileSync('sh', ['-c', 'command -v flock tar install'], { stdio: 'ignore' }); } catch { shell = false; }
const noShell = (GODOT_RELAY && 'Node only: the deploy script of the public relay') || (!shell && 'needs a Linux shell');

function deployment(t, dockerCp = 'cd "$STUB" && tar -c rooms.json') {
  const dir = folder(t);
  for (const d of ['bin', 'certs', 'renewed', 'backup', 'tmp']) mkdirSync(join(dir, d));
  writeFileSync(join(dir, 'bin', 'docker'), `#!/bin/sh\ncase "$1 $*" in\n  cp*) ${dockerCp} ;;\n  *State.Running*) echo true ;;\n  *' ps '*) echo c0 ;;\n  *) echo fine ;;\nesac\n`, { mode: 0o755 });
  writeFileSync(join(dir, 'rooms.json'), '{"secret":1}');
  for (const f of ['full.pem', 'key.pem']) writeFileSync(join(dir, 'renewed', f), `new ${f}`);
  writeFileSync(join(dir, 'relay.env'), `${Object.entries({ PROJECT: 'abuse-test', RELAY_IMAGE: 'x', BIND: '127.0.0.1', TLS_PORT: 1, PLAIN_PORT: 1, VOICE_PORT: 1, HEALTH_PORT: 1,
    CERT_DIR: join(dir, 'certs'), CERT_FILE: 'full.pem', KEY_FILE: 'key.pem', CERT_SOURCE_DIR: join(dir, 'renewed'), MAX_ROOMS: 1, BACKUP_DIR: join(dir, 'backup') }).map(([k, v]) => `${k}='${v}'`).join('\n')}\n`);
  writeFileSync(join(dir, 'victim'), 'untouched');
  const env = { ...process.env, PATH: `${join(dir, 'bin')}:${process.env.PATH}`, RELAY_ENV: join(dir, 'relay.env'), TMPDIR: join(dir, 'tmp'), STUB: dir };
  return { dir, env, run: (...a) => spawnSync('sh', [script, ...a], { env, encoding: 'utf8' }), victim: () => readFileSync(join(dir, 'victim'), 'utf8') };
}

test('relay.sh renew: a link waiting in the certificate folder is replaced, not followed', { skip: noShell }, (t) => {
  const d = deployment(t);
  symlinkSync(join(d.dir, 'victim'), join(d.dir, 'certs', '.key.pem.new'));
  const r = d.run('renew');
  assert.equal(d.victim(), 'untouched');
  assert.equal(r.status, 0, r.stdout + r.stderr);
  assert.equal(readFileSync(join(d.dir, 'certs', 'key.pem'), 'utf8'), 'new key.pem');
  assert.equal(statSync(join(d.dir, 'certs', 'key.pem')).mode & 0o777, 0o600);
});

test('relay.sh: the lock is no file another user can prepare', { skip: noShell }, (t) => {
  const d = deployment(t);
  symlinkSync(join(d.dir, 'victim'), join(d.dir, 'tmp', 'abuse-test.lock'));
  const r = d.run('backup-state');
  assert.equal(d.victim(), 'untouched');
  assert.equal(r.status, 0, r.stdout + r.stderr);
});

test('relay.sh backup-state: copies are for the owner only; a stopped run leaves no room secrets behind', { skip: noShell }, async (t) => {
  const d = deployment(t);
  assert.equal(d.run('backup-state').status, 0);
  const [copy] = readdirSync(join(d.dir, 'backup'));
  assert.equal(statSync(join(d.dir, 'backup', copy)).mode & 0o777, 0o600);
  const slow = deployment(t, 'cd "$STUB" && tar -c rooms.json; : >"$STUB/copied"; sleep 1');
  const p = spawn('sh', [script, 'backup-state'], { env: slow.env, stdio: 'ignore' });
  assert.ok(await until(() => existsSync(join(slow.dir, 'copied'))));
  p.kill('SIGTERM');
  await new Promise((r) => { p.once('exit', r); });
  assert.deepEqual(readdirSync(join(slow.dir, 'tmp')), []);
});

const sound = async (t, r, room) => {
  const file = join(folder(t), 'rooms.json');
  r.saveState(file);
  const again = await relay(t);
  again.loadState(file);
  return again.rooms.has(room);
};

test('state: a host who leaves a pair does not cost everybody their saved rooms', nodeOnly('the app relay keeps no state file'), async (t) => {
  const r = await relay(t);
  const { room } = await r.pair();
  const { a, b } = await r.pair();
  a.say({ t: 'leave' });
  await b.next('promoted');
  assert.ok(await sound(t, r, room));
});

for (const [name, msg] of [['hi with an endless number', '{"t":"hi","q":1e300}'], ['sd with a negative number', '{"t":"sd","n":-1}']]) {
  test(`state: ${name} does not cost everybody their saved rooms`, nodeOnly('the app relay keeps no state file'), async (t) => {
    const r = await relay(t);
    const { room } = await r.pair();
    const { a } = await r.pair();
    a.say(msg);
    a.say({ t: 'ping' });
    await a.next('pong');
    assert.ok(await sound(t, r, room));
  });
}

test('state: one damaged room is dropped alone', nodeOnly('the app relay keeps no state file'), async (t) => {
  const r = await relay(t);
  const [one, two] = [(await r.pair()).room, (await r.pair()).room];
  r.rooms.get(two).saved = [0, -1];
  assert.ok(await sound(t, r, one));
});

test('state: small changes to a large state do not rewrite it without pause', nodeOnly('the app relay keeps no state file'), async (t) => {
  const { createStateWriter } = await import('./restart.mjs');
  const big = { x: 'x'.repeat(1024 * 1024) };
  const w = createStateWriter({ file: join(folder(t), 'rooms.json'), records: () => Array(8).fill(big), urgentMs: 20 });
  for (const end = Date.now() + 2000; Date.now() < end; await wait(10)) w.touch(true);
  w.stop();
  await wait(300);
  assert.ok(w.stats.writes <= 3, `8 MB written ${w.stats.writes} times in 2 s`);
});

test('a refused connection is let go even if its peer never closes', async (t) => {
  const r = await relay(t, { maxConnsPerIp: 1 });
  await r.client();
  const mute = net.connect({ port: r.port, host: '127.0.0.1', allowHalfOpen: true });
  t.after(() => mute.destroy());
  mute.on('error', () => {});
  let ended = false;
  mute.on('end', () => { ended = true; });
  mute.resume();
  await new Promise((ok) => { mute.once('connect', ok); });
  await wait(2500);
  if (GODOT_RELAY) return assert.ok(ended, 'the one past the cap is closed');
  const held = await new Promise((ok) => { r.server.getConnections((_e, n) => ok(n)); });
  assert.equal(held, 1);
});

test('memory: deliveries made of tiny objects count for what they take', async (t) => {
  const r = await relay(t);
  const c = await r.client();
  c.say({ t: 'create' });
  await c.next('joined');
  // 1 MB on the wire, about 25 MB in memory
  for (let i = 0; i < 16; i++) c.say(`{"t":"gf","a":[${Array(21_000).fill('{}').join(',')}]}`);
  assert.equal((await c.next('error', 1500))?.code, 'queue_full');
});

test('memory: lines nobody finishes are bounded for all connections together', nodeOnly('in the app the cap of connections bounds them, below'), async (t) => {
  const r = await relay(t, { maxPartialBytes: 200_000 });
  const all = [];
  for (let i = 0; i < 10; i++) { const c = await r.client(); c.sock.write('x'.repeat(40_000)); all.push(c); }
  assert.ok(await until(() => all.filter((c) => c.closed).length >= 5), 'the ones past the total are closed');
  const honest = await r.client();
  honest.say({ t: 'create' });
  assert.ok(await honest.next('joined'), 'a client that finishes its lines still plays');
});

test('hi: asking for the waiting deliveries again and again is refused', async (t) => {
  const r = await relay(t);
  const c = await r.client();
  c.say({ t: 'create', n: 3 });
  await c.next('joined');
  for (let i = 0; i < 4; i++) c.say({ t: 'gf', echo: true, f: 'x'.repeat(50_000) });
  for (let i = 0; i < 20; i++) c.say({ t: 'hi', q: 0 });
  assert.ok(await until(() => c.closed));
  assert.ok(c.got.filter((m) => m.t === 'gf').length <= 40);
});

test('rate: empty lines count as messages', async (t) => {
  const r = await relay(t, { maxMsgPerSec: 50 });
  const c = await r.client();
  c.sock.write('\n'.repeat(5000));
  assert.equal((await c.next('error', 1500))?.code, 'rate_limited');
});

test('rate: bytes are limited too', async (t) => {
  const r = await relay(t, { maxBytesPerSec: 100_000 });
  const { a } = await r.pair();
  for (let i = 0; i < 30; i++) a.say({ t: 'x', f: 'x'.repeat(50_000) });
  assert.equal((await a.next('error', 1500))?.code, 'rate_limited');
});

test('rooms: one that never had two players makes way although something waits in it', async (t) => {
  const r = await relay(t, { maxRooms: 1, roomSpareMs: 50 });
  const c = await r.client('127.0.0.2');
  c.say('{"t":"create"}\n{"t":"gf"}');
  await c.next('joined');
  c.sock.destroy();
  await wait(200);
  const honest = await r.client('127.0.0.3');
  honest.say({ t: 'create' });
  assert.equal((await honest.next())?.t, 'joined');
});

test('viewers: whoever left on purpose stops watching at once', async (t) => {
  const r = await relay(t, { requireViewKey: true });
  const p = await r.pair();
  const [watch, screen] = [await r.client(), await r.client()];
  watch.say({ t: 'view', room: p.room, seat: 0, k: p.guestKey });
  screen.say({ t: 'view', room: p.room, seat: 0, pub: true, k: p.hostKey });
  assert.ok(await watch.next('viewing') && await screen.next('viewing'));
  p.b.say({ t: 'leave' });
  await p.a.next('peer_left');
  screen.say({ t: 'fr', w: 1, h: 1, z: 'p5d', d: 'x' });
  assert.equal(await watch.next('fr', 400), null);
  assert.equal(screen.closed, false, 'the one who stayed keeps showing');
});

test('viewers: a room takes a bounded number', async (t) => {
  const r = await relay(t);
  const p = await r.pair();
  let taken = 0;
  for (let i = 0; i < 40; i++) { const w = await r.client(); w.say({ t: 'view', room: p.room, seat: 0, k: p.hostKey }); if ((await w.next())?.t === 'viewing') taken++; }
  assert.ok(taken <= 24, `${taken} viewers`);
});

test('a player cannot speak to the partner with the relay\'s voice', async (t) => {
  const r = await relay(t);
  const { a, b } = await r.pair();
  await a.next('peer_joined');
  for (const m of [{ t: 'joined', room: 'OTHER', vk: '0' }, { t: 'error', code: 'update_required' }, { t: 'promoted' }, { t: 'peer_left', quit: true }, { t: 'x' }]) b.say(m);
  assert.ok(await a.next('x'));
  assert.deepEqual(a.got.map((m) => m.t), []);
});

test('numbers no game sends are not taken from a player', async (t) => {
  const r = await relay(t);
  const { a, b, room, hostKey } = await r.pair();
  a.say({ t: 'sd', n: 5 });
  b.say({ t: 'sd', n: 5 });
  b.say({ t: 'sd', n: -1 });
  b.say({ t: 'ping' });
  await b.next('pong');
  a.sock.destroy();
  await b.next('peer_left');
  const again = await r.client();
  again.say({ t: 'join', room, seat: 0, v: 4, k: hostKey });
  assert.equal((await again.next('joined'))?.saved, 5);
});

test('a connection that enters no room is let go, pings or not', async (t) => {
  const r = await relay(t, { noRoomMs: 500 });
  const idle = await r.client();
  const { a } = await r.pair();
  const ping = setInterval(() => { idle.say({ t: 'ping' }); a.say({ t: 'ping' }); }, 100);
  t.after(() => clearInterval(ping));
  assert.ok(await until(() => idle.closed, 2500));
  assert.equal(a.closed, false, 'a player stays');
});

// ---- the relay inside the app: a device on the same network, or a partner with a changed game, against a phone

test('app: connections are bounded for one device and for all together', godotOnly, async (t) => {
  const r = await relay(t, { maxConnsPerIp: 3, maxConns: 5 });
  const some = async (from, n) => { const all = []; for (let i = 0; i < n; i++) { const c = await r.client(from); c.sock.write('x'.repeat(40_000)); all.push(c); } await wait(300); return all.filter((c) => !c.closed).length; };
  assert.equal(await some('127.0.0.2', 6), 3);
  assert.equal(await some('127.0.0.3', 6), 2);
});

test('app: one device cannot hold every room', godotOnly, async (t) => {
  const r = await relay(t, { maxRoomsPerIp: 3 });
  const answers = [];
  for (let i = 0; i < 5; i++) { const c = await r.client('127.0.0.2'); c.say({ t: 'create' }); answers.push((await c.next())?.code ?? 'joined'); }
  assert.deepEqual(answers, ['joined', 'joined', 'joined', 'too_many_rooms', 'too_many_rooms']);
  const honest = await r.client('127.0.0.3');
  honest.say({ t: 'create' });
  assert.equal((await honest.next())?.t, 'joined');
});

test('app: queued deliveries are bounded for all rooms together, and a short queue is still served', godotOnly, async (t) => {
  const r = await relay(t, { maxTotalBytes: 100_000 });
  const one = async () => { const c = await r.client(); c.say({ t: 'create' }); await c.next('joined'); return c; };
  for (let i = 0; i < 2; i++) { const c = await one(); c.say({ t: 'gf', f: 'x'.repeat(50_000) }); }
  const big = await one();
  big.say({ t: 'gf', uid: 'aaaaaaaa', f: 'x'.repeat(50_000) });
  assert.equal((await big.next('error', 1500))?.code, 'queue_full');
  const honest = await one();
  honest.say({ t: 'gf', uid: 'bbbbbbbb', f: 'small' });
  assert.ok(await honest.next('ga'));
});

test('app: the screen of a Local game is neither shown to nor replaced by a device without the secret', godotOnly, async (t) => {
  const r = await relay(t, { secret: true });
  const host = await r.client();
  host.say({ t: 'join', room: `${r.room}~${r.key}`, seat: 0, v: 4 });
  await host.next('joined');
  for (const pub of [false, true]) {
    const stranger = await r.client('127.0.0.9');
    stranger.say({ t: 'view', room: r.room, seat: 0, pub });
    assert.equal((await stranger.next())?.code, 'view_denied');
  }
  const mine = await r.client(); // the address that joined with the secret, as an app without a seat secret does
  mine.say({ t: 'view', room: r.room, seat: 0 });
  assert.equal((await mine.next())?.t, 'viewing');
});

test('app: room codes cannot be found by trying, and who has the secret is not held back', godotOnly, async (t) => {
  const r = await relay(t, { secret: true });
  const guess = await r.client('127.0.0.9');
  for (let i = 0; i < 30; i++) guess.say({ t: 'join', room: `Z${String(i).padStart(3, '2')}` });
  assert.ok(await until(() => guess.got.length >= 30));
  guess.got.length = 0;
  // past that, a right code looks like any other
  for (const m of [{ t: 'join', room: r.room }, { t: 'view', room: r.room, seat: 0 }]) { guess.say(m); assert.equal((await guess.next())?.code, 'too_many_attempts'); }
  guess.say({ t: 'join', room: `${r.room}~${r.key}`, seat: 1 });
  assert.equal((await guess.next())?.t, 'joined');
});

test('app: a made-up seat secret on view does not get round the limit on codes', godotOnly, async (t) => {
  const r = await relay(t, { secret: true });
  const player = await r.client();
  player.say({ t: 'join', room: `${r.room}~${r.key}`, seat: 1, v: 4 }); // seat 0 of a reserved room gives its secret to this device only
  const { vk } = await player.next('joined');
  const guess = await r.client('127.0.0.9');
  const view = async (room, k) => { guess.say({ t: 'view', room, seat: 0, k }); return await guess.next(); };
  for (let i = 0; i < 30; i++) guess.say({ t: 'view', room: i % 2 ? r.room : 'ZZZZ', seat: 0, k: 'f'.repeat(24) }); // a right code with a wrong secret counts as well
  assert.ok(await until(() => guess.got.length >= 30));
  guess.got.length = 0;
  for (const room of [r.room, 'ZZZZ']) assert.equal((await view(room, 'f'.repeat(24)))?.code, 'too_many_attempts');
  assert.equal((await view(r.room, vk))?.t, 'viewing', 'who holds a real secret is not held back');
});

test('app: after the app was held still, what had piled up is not taken for a flood', { skip: godotOnly.skip || (process.platform !== 'linux' && 'needs SIGSTOP') }, async (t) => {
  const r = await relay(t, { maxMsgPerSec: 100 });
  const { a, b } = await r.pair();
  await wait(100);
  r.process.kill('SIGSTOP');
  for (let i = 0; i < 40; i++) { a.say(Array(10).fill('{"t":"x"}').join('\n')); await wait(100); } // 100 a second, as allowed
  r.process.kill('SIGCONT');
  await wait(1000);
  assert.equal(a.closed, false);
  assert.ok(b.got.filter((m) => m.t === 'x').length >= 400);
});

let openssl = true;
try { execFileSync('openssl', ['version'], { stdio: 'ignore' }); } catch { openssl = false; }

test('TLS: one address cannot start handshakes without pause', { skip: (GODOT_RELAY && 'Node only: the app relay has no TLS') || (!openssl && 'openssl is not installed') }, async (t) => {
  const dir = folder(t);
  const [certFile, keyFile] = [join(dir, 'c.pem'), join(dir, 'k.pem')];
  execFileSync('openssl', ['req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:prime256v1', '-nodes', '-days', '1', '-subj', '/CN=x', '-keyout', keyFile, '-out', certFile], { stdio: 'ignore' });
  const secure = createTlsListener({ onConnection: (s) => { s.on('error', () => {}); }, certFile, keyFile, exemptLoopback: false });
  await new Promise((r) => { secure.listen(0, '127.0.0.1', r); });
  t.after(() => secure.close());
  const enter = (from) => new Promise((ok) => {
    const s = tls.connect({ port: secure.address().port, host: '127.0.0.1', localAddress: from, rejectUnauthorized: false }, () => { s.destroy(); ok(true); });
    s.on('error', () => ok(false));
    s.on('close', () => ok(false));
  });
  let entered = 0;
  const start = Date.now();
  for (let i = 0; i < 200; i++) if (await enter('127.0.0.2')) entered++;
  assert.ok(entered <= 61 + 10 * (Date.now() - start) / 1000, `${entered} handshakes in ${Date.now() - start} ms`);
  assert.ok(await enter('127.0.0.3'), 'another address enters');
});
