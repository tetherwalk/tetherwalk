// SPDX-License-Identifier: GPL-3.0-or-later

// A restart of the relay (STATE_FILE): the real program, stopped with SIGTERM or killed outright (SIGKILL) and started again.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync, statSync, writeFileSync, readFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createServer } from './server.mjs';
import { STATE_URGENT_MS, createStateWriter } from './restart.mjs';

const INDEX = fileURLToPath(new URL('./index.mjs', import.meta.url));
const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });
const freePort = () => new Promise((ok) => { const s = net.createServer().listen(0, '127.0.0.1', () => { const { port } = s.address(); s.close(() => ok(port)); }); });

async function setup(t) {
  const dir = mkdtempSync(join(tmpdir(), 'relay-state-'));
  const file = join(dir, 'rooms.json');
  const port = await freePort();
  const socks = [];
  const procs = [];
  t.after(() => { socks.forEach((s) => s.destroy()); procs.forEach((p) => p.kill('SIGKILL')); rmSync(dir, { recursive: true, force: true }); });
  const start = async () => {
    const p = spawn(process.execPath, [INDEX, String(port)], { env: { ...process.env, HOST: '127.0.0.1', VOICE: 'off', STATE_FILE: file }, stdio: ['ignore', 'pipe', 'inherit'] });
    procs.push(p);
    const lines = [];
    await new Promise((ok, no) => {
      p.stdout.on('data', (d) => { lines.push(String(d)); if (String(d).includes('listening')) ok(); });
      p.on('exit', () => no(new Error(`the relay exited: ${lines.join('')}`)));
    });
    const stop = () => new Promise((ok) => { p.on('exit', ok); p.kill('SIGTERM'); });
    const kill = () => new Promise((ok) => { p.on('exit', ok); p.kill('SIGKILL'); });
    return { lines, stop, kill };
  };
  const dial = () => {
    const sock = net.connect(port, '127.0.0.1');
    socks.push(sock);
    const got = [];
    let rest = '';
    sock.setEncoding('utf8');
    sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
    sock.on('error', () => {});
    const say = (m) => sock.write(`${JSON.stringify(m)}\n`);
    const next = async (type) => {
      const until = Date.now() + 15_000; // a confirmation waits for the disk, and a busy machine takes seconds to sync a file
      while (Date.now() < until) {
        while (got.length) { const m = got.shift(); if (!type || m.t === type) return m; }
        await wait(10);
      }
      return undefined;
    };
    return { say, next, end: () => sock.destroy(), ask: (m) => { say(m); return next(); } };
  };
  return { file, start, dial };
}

test('a pair keeps playing across a restart, with its secrets and pending deliveries', async (t) => {
  const s = await setup(t);
  const first = await s.start();
  const host = s.dial();
  const h = await host.ask({ t: 'create', v: 4 });
  const guest = s.dial();
  const g = await guest.ask({ t: 'join', room: h.room, v: 4 });
  guest.say({ t: 'hi', q: 0 });
  host.say({ t: 'gf', k: 1, i: 13, n: 1 });
  assert.equal((await guest.next('gf')).id, 1);
  await first.stop();
  assert.equal(statSync(s.file).mode & 0o777, 0o600);
  assert.ok(!first.lines.join('').includes(h.room));
  const second = await s.start();
  assert.ok(existsSync(s.file), 'kept until a newer one replaces it');
  const back = s.dial();
  const j = await back.ask({ t: 'join', room: h.room, seat: 1, v: 4, k: g.vk });
  assert.deepEqual([j.t, j.host, j.vk], ['joined', false, g.vk]);
  const again = s.dial();
  assert.equal((await again.ask({ t: 'join', room: h.room, seat: 0, v: 4, k: h.vk })).host, true);
  back.say({ t: 'hi', n: 0, q: 0, l: 'x' });
  assert.equal((await back.next('gf')).id, 1, 'the delivery not yet in a save is sent again');
  again.say({ t: 'gf', k: 1, i: 14, n: 1 });
  assert.equal((await back.next('gf')).id, 2);
  assert.ok(!second.lines.join('').includes(h.room));
});

test('the secret of somebody who came in later with the code survives a restart, below the first holder\'s', async (t) => {
  const s = await setup(t);
  const first = await s.start();
  const host = s.dial();
  const h = await host.ask({ t: 'create', v: 4 });
  const guest = s.dial();
  const g = await guest.ask({ t: 'join', room: h.room, v: 4 });
  guest.end();
  await host.next('peer_left');
  const x = await s.dial().ask({ t: 'join', room: h.room, v: 4 });
  await first.stop();
  await s.start();
  assert.equal((await s.dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: x.vk })).vk, x.vk);
  assert.equal((await s.dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: g.vk })).vk, g.vk);
  assert.equal((await s.dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: x.vk })).code, 'no_such_room');
});

test('a damaged or a stale file does not stop the relay and brings no room back', async (t) => {
  const s = await setup(t);
  const room = { code: 'ABCD', n: 2, saved: [0, 0], next: [0, 0], q: [[], []], vk: [null, null, null] };
  for (const [text, why] of [['{"v":1,"rooms":[', 'damaged'], ['{"v":1,"rooms":[{"code":5}]}', 'damaged'],
    [JSON.stringify({ v: 1, at: Date.now(), rooms: [{ ...room, later: [[], [7], []] }] }), 'damaged'],
    [JSON.stringify({ v: 1, at: Date.now() - 25 * 3600_000, rooms: [room] }), 'too old']]) {
    writeFileSync(s.file, text);
    const relay = await s.start();
    assert.equal((await s.dial().ask({ t: 'join', room: 'ABCD' })).code, 'no_such_room');
    assert.ok(relay.lines.join('').includes(why), relay.lines.join(''));
    await relay.stop();
    assert.ok(!readFileSync(s.file, 'utf8').includes('ABCD'));
  }
});

test('killed outright: a delivery a second old comes back exactly once, a confirmed one does not, and ids jump', async (t) => {
  const s = await setup(t);
  const first = await s.start();
  const host = s.dial();
  const h = await host.ask({ t: 'create', v: 4 });
  const guest = s.dial();
  const g = await guest.ask({ t: 'join', room: h.room, v: 4 });
  guest.say({ t: 'hi', q: 0 });
  host.say({ t: 'gf', k: 1, i: 13 });
  host.say({ t: 'gf', k: 1, i: 14 });
  assert.equal((await guest.next('gf')).id, 1);
  assert.equal((await guest.next('gf')).id, 2);
  guest.say({ t: 'sd', n: 1, q: 1 });
  await wait(1500);
  // the relay writes within a second (STATE_URGENT_MS); on a starved computer give it longer before pulling the plug
  const saved = () => { try { return JSON.parse(readFileSync(s.file, 'utf8')).rooms[0].q[1].map((it) => it.id).join() === '2'; } catch { return false; } };
  for (let i = 0; i < 1000 && !saved(); i++) await wait(10);
  assert.ok(saved());
  assert.ok(STATE_URGENT_MS <= 500);
  assert.equal(statSync(s.file).mode & 0o777, 0o600);
  await first.kill();
  const second = await s.start();
  const back = s.dial();
  assert.equal((await back.ask({ t: 'join', room: h.room, seat: 1, v: 4, k: g.vk })).t, 'joined');
  back.say({ t: 'hi', q: 0 });
  assert.equal((await back.next('gf')).id, 2, 'the unconfirmed one, once');
  back.say({ t: 'ping' });
  assert.equal((await back.next()).t, 'pong', 'and nothing else');
  // a second crash before anything changed loses nothing and jumps again
  const nextIds = () => { const f = JSON.parse(readFileSync(s.file, 'utf8')); return [f.unplanned, f.rooms[0].next]; };
  assert.deepEqual(nextIds(), [true, [1000, 1002]], `written at start, before any change: ${second.lines.join('')}`);
  await second.kill();
  const third = await s.start();
  assert.deepEqual(nextIds(), [true, [2000, 2002]], third.lines.join(''));
  const again = s.dial();
  assert.equal((await again.ask({ t: 'join', room: h.room, seat: 0, v: 4, k: h.vk })).t, 'joined');
  const other = s.dial();
  assert.equal((await other.ask({ t: 'join', room: h.room, seat: 1, v: 4, k: g.vk })).t, 'joined');
  other.say({ t: 'hi', q: 0 });
  assert.equal((await other.next('gf')).id, 2, 'still unconfirmed');
  again.say({ t: 'gf', k: 1, i: 15 });
  assert.equal((await other.next('gf')).id, 2 + 1000 + 1000 + 1, 'ids that may have been used since the last write are skipped');
});

test('the state file is written when something changed, soon for what must not be lost, later for the rest', async (t) => {
  const s = await setup(t);
  const relay = createServer({ statsMs: 0 });
  await new Promise((ok) => { relay.server.listen(0, '127.0.0.1', ok); });
  const socks = [];
  t.after(() => { socks.forEach((c) => c.destroy()); relay.server.close(); });
  const writer = relay.persist(s.file, { urgentMs: 300, slowMs: 1500 });
  t.after(() => writer.stop());
  const dial = async () => { const c = net.connect(relay.server.address().port, '127.0.0.1'); socks.push(c); c.on('data', () => {}); await new Promise((ok) => { c.on('connect', ok); }); return (m) => c.write(`${JSON.stringify(m)}\n`); };
  await wait(150);
  assert.ok(!existsSync(s.file), 'nothing changed, nothing written');
  const say = await dial();
  say({ t: 'create', v: 4 });
  // the disk may be slow on a busy computer: wait for the write, then see that no other one follows
  const written = async (n, why) => {
    for (let i = 0; i < 500 && writer.stats.writes < n; i++) await wait(10);
    await wait(500);
    assert.equal(writer.stats.writes, n, why);
  };
  await written(1, 'a room made is written soon');
  say({ t: 'pos', x: 1 });
  say({ t: 'ping' });
  await written(1, 'positions and pings change nothing');
  for (let i = 0; i < 20; i++) say({ t: 'gf', k: i });
  await written(2, 'a burst of deliveries is one write');
  const dropped = Date.now();
  socks[0].destroy();
  await written(2, 'a dropped player can wait');
  await written(3, 'but not for ever');
  assert.ok(Date.now() - dropped >= 1500);
  assert.equal(JSON.parse(readFileSync(s.file, 'utf8')).rooms[0].q[1].length, 20);
  assert.ok(!existsSync(`${s.file}.new`));
});

test('a change that cannot wait is not held back by the pause a large file asks for', async (t) => {
  const s = await setup(t);
  const big = 'a'.repeat(8_000_000); // at 4 MB a second: 2 s of rest after each write
  const writer = createStateWriter({ file: s.file, records: () => [{ big }], urgentMs: 10 });
  const alive = setInterval(() => {}, 100); // the writer's own timer does not keep the process up
  t.after(() => { writer.stop(); clearInterval(alive); });
  await new Promise((ok) => { writer.after(ok); });
  const from = Date.now();
  await new Promise((ok) => { writer.after(ok, true); });
  assert.ok(Date.now() - from < 1500, `${Date.now() - from} ms`);
});

// ---- deliveries named by their sender (`uid`) ----

for (const [name, how] of [['a restart', 'stop'], ['kill -9', 'kill']]) {
  test(`the deliveries a seat sent are remembered across ${name}`, async (t) => {
    const s = await setup(t);
    const first = await s.start();
    const host = s.dial();
    const h = await host.ask({ t: 'create', v: 4 });
    host.say({ t: 'gf', k: 1, i: 13, n: 1, uid: '0123456789abcdef' });
    assert.equal((await host.next('ga')).uid, '0123456789abcdef'); // nobody there to take it: answered once it is on disk
    await first[how]();
    await s.start();
    const back = s.dial();
    await back.ask({ t: 'join', room: h.room, seat: 0, v: 4, k: h.vk });
    back.say({ t: 'gf', k: 1, i: 13, n: 1, uid: '0123456789abcdef' });
    assert.ok(await back.next('ga'));
    const guest = s.dial();
    await guest.ask({ t: 'join', room: h.room, v: 4 });
    guest.say({ t: 'hi', q: 0 });
    guest.say({ t: 'ping' });
    let got = 0;
    for (let m = await guest.next(); m && m.t !== 'pong'; m = await guest.next()) if (m.t === 'gf') got++;
    assert.equal(got, 1);
  });
}

test('kill -9 before the ga: sent again, delivered once', async (t) => {
  const s = await setup(t);
  const first = await s.start();
  const host = s.dial();
  const h = await host.ask({ t: 'create', v: 4 });
  for (let i = 0; i < 1500 && !(existsSync(s.file) && readFileSync(s.file, 'utf8').includes(h.room)); i++) await wait(10); // the room itself is on disk
  host.say({ t: 'gf', k: 1, i: 13, n: 1, uid: 'feedfacefeedface' });
  host.say({ t: 'ping' });
  assert.equal((await host.next()).t, 'pong', 'no ga yet');
  await first.kill();
  await s.start();
  const back = s.dial();
  await back.ask({ t: 'join', room: h.room, seat: 0, v: 4, k: h.vk });
  back.say({ t: 'gf', k: 1, i: 13, n: 1, uid: 'feedfacefeedface' });
  assert.ok(await back.next('ga'));
  const guest = s.dial();
  await guest.ask({ t: 'join', room: h.room, v: 4 });
  guest.say({ t: 'hi', q: 0 });
  guest.say({ t: 'ping' });
  let got = 0;
  for (let m = await guest.next(); m && m.t !== 'pong'; m = await guest.next()) if (m.t === 'gf') got++;
  assert.equal(got, 1);
});

test('a memory of deliveries that makes no sense leaves the state file unread', async (t) => {
  const s = await setup(t);
  const room = { code: 'ABCD', n: 2, saved: [0, 0], next: [0, 0], q: [[], []], vk: [null, null, null] };
  for (const [seen, n] of [[[[], []], 1], [undefined, 1], [[[]], 0], [[['nothex!!'], []], 0], [[Array(257).fill('00000000'), []], 0], ['x', 0]]) {
    writeFileSync(s.file, JSON.stringify({ v: 1, at: Date.now(), rooms: [{ ...room, seen }] }));
    const made = createServer();
    made.loadState(s.file);
    assert.equal(made.rooms.size, n, JSON.stringify(seen)?.slice(0, 60));
  }
});
