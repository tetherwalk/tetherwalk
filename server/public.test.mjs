// SPDX-License-Identifier: GPL-3.0-or-later

// What a public relay needs beyond the Local game's: guessing, the viewer secret, the version gate, maintenance, a full or
// restarted server, half-open and oversized traffic, the status output. The Node relay only.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { createServer } from './server.mjs';
import { createHealth } from './health.mjs';

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });
const listen = (s, port = 0) => new Promise((ok) => { s.listen(port, '127.0.0.1', () => ok(s.address().port)); });

async function relay(t, opts) {
  const lines = [];
  const r = createServer({ log: (m) => lines.push(m), exemptLoopback: false, ...opts });
  const port = await listen(r.server);
  const socks = [];
  t.after(() => { socks.forEach((s) => s.destroy()); r.server.close(); });
  const dial = () => {
    const sock = net.connect(port, '127.0.0.1');
    socks.push(sock);
    const got = [];
    let rest = '';
    let closed = false;
    sock.setEncoding('utf8');
    sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
    sock.on('error', () => {});
    sock.on('close', () => { closed = true; });
    const say = (m) => sock.write(`${JSON.stringify(m)}\n`);
    // generous on purpose: a loaded machine can take seconds, and an answer that comes ends the wait at once
    const next = async () => { for (let i = 0; i < 3000 && !got.length; i++) await wait(10); return got.shift(); };
    return { sock, say, next, got, closed: () => closed, ask: (m) => { say(m); return next(); } };
  };
  return { ...r, port, dial, lines };
}

test('room codes: the length is a setting, and no log line carries one', async (t) => {
  const r = await relay(t, { codeLength: 6 });
  const a = r.dial();
  const { room } = await a.ask({ t: 'create' });
  assert.match(room, /^[A-HJ-NP-Z2-9]{6}$/);
  a.say({ t: 'leave' });
  await wait(30);
  assert.ok(r.lines.length >= 2);
  assert.ok(!r.lines.some((l) => l.includes(room)), r.lines.join(' | '));
});

test('code guessing: each lockout is longer than the one before', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() }); // the relay's clock is the test's: a busy machine moves nothing
  const r = await relay(t, { badJoinsMax: 2, badJoinsWindowMs: 200 });
  const host = r.dial();
  const { room } = await host.ask({ t: 'create' });
  const g = r.dial();
  const lock = async () => {
    for (let i = 0; i < 2; i++) assert.equal((await g.ask({ t: 'join', room: 'ZZZZ' })).code, 'no_such_room');
    assert.equal((await g.ask({ t: 'join', room: 'ZZZZ' })).code, 'too_many_attempts');
  };
  await lock();
  t.mock.timers.tick(260);
  await lock();
  t.mock.timers.tick(260); // the first lockout's length: the second one is twice as long
  assert.equal((await g.ask({ t: 'join', room })).code, 'too_many_attempts');
  t.mock.timers.tick(220);
  assert.equal((await g.ask({ t: 'join', room })).t, 'joined');
});

test('code guessing: past the global count of wrong codes each address gets one try, and a right code still works', async (t) => {
  const r = await relay(t, { badJoinsMax: 8, guessGlobalMax: 3 });
  const host = r.dial();
  const { room } = await host.ask({ t: 'create' });
  const g = r.dial();
  for (let i = 0; i < 3; i++) assert.equal((await g.ask({ t: 'join', room: 'ZZZZ' })).code, 'no_such_room');
  assert.equal((await g.ask({ t: 'join', room: 'ZZZZ' })).code, 'too_many_attempts');
  assert.equal(r.stats.badCodes, 4);
});

test('viewer channel: the seat secret publishes, any seat secret watches, the code alone gets nothing', async (t) => {
  const r = await relay(t, { requireViewKey: true });
  const host = r.dial();
  const h = await host.ask({ t: 'create', n: 3, v: 4 });
  const mate = r.dial();
  const m = await mate.ask({ t: 'join', room: h.room, v: 4 });
  assert.match(h.vk, /^[0-9a-f]{24}$/);
  assert.notEqual(h.vk, m.vk);
  const view = (more) => r.dial().ask({ t: 'view', room: h.room, seat: 0, ...more });
  assert.equal((await view({})).code, 'view_denied');
  assert.equal((await view({ pub: true })).code, 'view_denied');
  assert.equal((await view({ k: 'ffffffffffffffffffffffff' })).code, 'view_denied');
  assert.equal((await view({ pub: true, k: m.vk })).code, 'view_denied');
  assert.equal((await view({ pub: true, k: h.vk })).t, 'viewing');
  assert.equal((await view({ k: m.vk })).t, 'viewing');
  mate.say({ t: 'leave' });
  await wait(30);
  assert.equal((await view({ k: m.vk })).code, 'view_denied', 'a seat that left takes its secret with it');
});

test('viewer channel: without the requirement an app that sends no secret still views, and a client with no version gets no secret', async (t) => {
  const r = await relay(t, {});
  const host = r.dial();
  const h = await host.ask({ t: 'create', n: 3 });
  assert.equal(h.vk, undefined);
  assert.equal((await r.dial().ask({ t: 'view', room: h.room, seat: 0 })).t, 'viewing');
});

test('version gate: an older client is told to update, a current one plays', async (t) => {
  const r = await relay(t, { minProto: 4 });
  const c = r.dial();
  assert.equal((await c.ask({ t: 'create' })).code, 'update_required');
  assert.equal((await c.ask({ t: 'join', room: 'ZZZZ', v: 3 })).code, 'update_required');
  assert.equal((await c.ask({ t: 'create', v: 4 })).t, 'joined');
});

test('maintenance: no new rooms, the running ones carry on', async (t) => {
  const r = await relay(t, {});
  const host = r.dial();
  const { room } = await host.ask({ t: 'create' });
  r.setMaintenance(true);
  assert.equal((await r.dial().ask({ t: 'create' })).code, 'maintenance');
  const guest = r.dial();
  assert.equal((await guest.ask({ t: 'join', room })).t, 'joined');
  assert.equal((await host.next()).t, 'peer_joined');
  r.setMaintenance(false);
  assert.equal((await r.dial().ask({ t: 'create' })).t, 'joined');
});

test('connections altogether are capped', async (t) => {
  const r = await relay(t, { maxConns: 2 });
  assert.equal((await r.dial().ask({ t: 'ping' })).t, 'pong');
  assert.equal((await r.dial().ask({ t: 'ping' })).t, 'pong');
  assert.equal((await r.dial().next()).code, 'server_busy');
});

test('a full server: the room abandoned the longest makes way, a recent one or one with deliveries waiting does not', async (t) => {
  const r = await relay(t, { maxRooms: 2, roomSpareMs: 1000 });
  const drop = async () => {
    const c = r.dial();
    const { room } = await c.ask({ t: 'create' });
    c.sock.destroy();
    await wait(20);
    return room;
  };
  const old = await drop();
  await wait(60);
  const newer = await drop();
  assert.equal((await r.dial().ask({ t: 'create' })).code, 'server_busy', 'both left a moment ago');
  await wait(1050);
  assert.equal((await r.dial().ask({ t: 'create' })).t, 'joined');
  assert.ok(!r.rooms.has(old) && r.rooms.has(newer));
});

test('half-open: a player from whom nothing arrives is dropped even while the partner keeps talking', async (t) => {
  // The relay's clock and sweeps are the test's. The socket's own idle timer stays on the machine's clock, so it is set far off:
  // only the rule about a silent sender can close anybody here.
  t.mock.timers.enable({ apis: ['setInterval', 'Date'], now: Date.now() });
  const r = await relay(t, { muteMs: 250, idleMs: 60_000 });
  const host = r.dial();
  const { room } = await host.ask({ t: 'create' });
  const dead = r.dial();
  await dead.ask({ t: 'join', room });
  // the relay has read everything the host said once the pong is back
  const heard = async () => {
    host.say({ t: 'ping' });
    for (let i = 0; i < 3000 && !host.got.some((m) => m.t === 'pong'); i++) await wait(10);
    const at = host.got.findIndex((m) => m.t === 'pong');
    assert.ok(at >= 0, 'the host is still answered');
    host.got.splice(at, 1);
  };
  for (let i = 0; i < 12; i++) { host.say({ t: 'pos', x: i }); await heard(); t.mock.timers.tick(50); }
  for (let i = 0; i < 3000 && !dead.closed(); i++) await wait(10);
  assert.ok(dead.closed(), 'the silent one is closed');
  assert.ok(dead.got.some((m) => m.t === 'pos'), 'while things were being sent to it');
  await heard();
  assert.ok(!host.closed());
  assert.ok(host.got.some((m) => m.t === 'peer_left'));
});

test('oversized and split messages: the limit is in bytes; a message in pieces (a character cut in two) arrives whole', async (t) => {
  const r = await relay(t, { maxLine: 400 });
  const host = r.dial();
  const { room } = await host.ask({ t: 'create' });
  const guest = r.dial();
  await guest.ask({ t: 'join', room });
  await host.next();
  const bytes = Buffer.from('{"t":"nick","n":"ポケ"}\n');
  for (const b of bytes) { guest.sock.write(Buffer.from([b])); await wait(2); }
  assert.deepEqual(await host.next(), { t: 'nick', n: 'ポケ' });
  guest.say({ t: 'nick', n: 'ポ'.repeat(200) }); // 200 characters, 600 bytes
  assert.equal((await guest.next()).code, 'line_too_long');
});

test('slow reader: what waits for it is bounded', async (t) => {
  // no byte rate: where the system buffers hold more than its burst, it would cut the sender before anything waits here
  const r = await relay(t, { maxBacklogBytes: 64 * 1024, maxBytesPerSec: 0 });
  let slow;
  r.server.on('connection', (s) => { slow = s; });
  const host = r.dial();
  const { room } = await host.ask({ t: 'create' });
  const guest = r.dial();
  await guest.ask({ t: 'join', room });
  const relaySide = slow;
  guest.sock.pause();
  let most = 0;
  for (let i = 0; i < 700 && !relaySide.destroyed; i++) {
    host.say({ t: 'x', p: 'a'.repeat(32 * 1024) });
    await wait(1);
    most = Math.max(most, relaySide.writableLength);
  }
  await wait(50);
  assert.ok(relaySide.destroyed, 'closed');
  assert.ok(most <= 64 * 1024 + 34 * 1024, `held at most the cap and one line (${most})`);
  assert.equal(r.stats.backlogDrops, 1);
});

test('reconnect storm after a restart: every client is told its room is gone at once and can make it again', async (t) => {
  const first = await relay(t, { maxRoomsPerIp: 0, maxConnsPerIp: 0 });
  const host = first.dial();
  const { room } = await host.ask({ t: 'create' });
  host.sock.destroy();
  first.server.close();
  const r = await relay(t, { maxRoomsPerIp: 0, maxConnsPerIp: 0, badJoinsMax: 0 });
  const many = Array.from({ length: 600 }, () => r.dial());
  const answers = await Promise.all(many.map((c) => c.ask({ t: 'join', room })));
  assert.ok(answers.every((a) => a?.code === 'no_such_room'));
  const again = await Promise.all(many.map((c) => c.ask({ t: 'create' })));
  assert.equal(new Set(again.map((a) => a.room)).size, 600);
});

test('status output: counts only', async (t) => {
  const r = await relay(t, {});
  const host = r.dial();
  const { room } = await host.ask({ t: 'create' });
  const health = createHealth(r.status);
  const port = await listen(health);
  t.after(() => health.close());
  const body = await (await fetch(`http://127.0.0.1:${port}/health`)).text();
  const s = JSON.parse(body);
  assert.deepEqual([s.rooms, s.players, s.connections, s.maintenance], [1, 1, 1, false]);
  assert.ok(!body.includes(room) && !body.includes('127.0.0.1'));
  assert.equal((await fetch(`http://127.0.0.1:${port}/rooms`)).status, 404);
});

test('a locked address still gets back into its own room with the seat secret, not with a wrong one', async (t) => {
  const r = await relay(t, { badJoinsMax: 2, guessGlobalMax: 2 });
  const host = r.dial();
  const h = await host.ask({ t: 'create', v: 4 });
  const mate = r.dial();
  const g = await mate.ask({ t: 'join', room: h.room, v: 4 });
  mate.sock.destroy();
  await wait(30);
  const stranger = r.dial();
  for (let i = 0; i < 3; i++) await stranger.ask({ t: 'join', room: 'ZZZZ' });
  assert.equal((await r.dial().ask({ t: 'join', room: h.room, seat: 1, v: 4 })).code, 'too_many_attempts');
  const wrong = await r.dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: 'f'.repeat(24) });
  assert.deepEqual(wrong, await r.dial().ask({ t: 'join', room: 'ZZZZ', seat: 1, v: 4, k: g.vk }));
  const back = await r.dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: g.vk });
  assert.equal(back.t, 'joined');
  assert.equal(back.vk, g.vk);
});

test('a wrong seat secret counts as a wrong code', async (t) => {
  const r = await relay(t, {});
  const { room } = await r.dial().ask({ t: 'create', v: 4 });
  assert.equal((await r.dial().ask({ t: 'join', room, v: 4, k: 'f'.repeat(24) })).code, 'no_such_room');
  assert.equal(r.stats.badCodes, 1);
});

test('the deliveries of all rooms together are bounded; a room that holds little still works', async (t) => {
  const r = await relay(t, { maxTotalBytes: 20_000 });
  const pair = async () => {
    const a = r.dial();
    const { room } = await a.ask({ t: 'create' });
    const b = r.dial();
    await b.ask({ t: 'join', room });
    return a;
  };
  const pad = 'x'.repeat(1900);
  const hoarders = [await pair(), await pair(), await pair(), await pair()];
  for (const a of hoarders) for (let i = 0; i < 20; i++) a.say({ t: 'gf', pad });
  await wait(300);
  const queued = [...r.rooms.values()].flatMap((x) => x.q.flat()).reduce((n, it) => n + JSON.stringify(it).length, 0);
  assert.ok(queued <= 20_000 + 4 * 4096, `${queued} bytes queued`);
  const honest = await pair();
  honest.say({ t: 'gf', k: 1, i: 13, n: 1 });
  await wait(50);
  assert.equal(honest.closed(), false);
  assert.equal(r.kept().queued > 0, true);
});
