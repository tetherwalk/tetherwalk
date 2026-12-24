// SPDX-License-Identifier: GPL-3.0-or-later

// Relay hardening: the limits for a public server (rooms and connections per address, messages a second, the message size, an idle room,
// room-code guessing, malformed input). The Node relay only: the portal's GDScript relay serves the Local game and is not exposed.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { addressKey, createServer, LIMITS, ROOM_TTL_MS } from './server.mjs';

const open = new Set(); // a failed assertion must not leave a listening server behind
after(() => { for (const stop of open) stop(); });

async function start(opts = {}) {
  const { server, rooms, stats, report } = createServer({ exemptLoopback: false, ...opts });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const clients = [];
  const stop = async () => { open.delete(stop); for (const c of clients) c.sock.destroy(); await new Promise((r) => server.close(r)); };
  open.add(stop);
  return { rooms, stats, report, port: server.address().port, clients, stop };
}

async function connect(s) {
  const sock = net.connect(s.port, '127.0.0.1');
  sock.setEncoding('utf8');
  const c = { sock, msgs: [], waiters: [], closed: false };
  let buf = '';
  sock.on('data', (d) => {
    buf += d;
    let nl;
    while ((nl = buf.indexOf('\n')) >= 0) {
      const m = JSON.parse(buf.slice(0, nl));
      buf = buf.slice(nl + 1);
      const w = c.waiters.shift();
      if (w) w(m); else c.msgs.push(m);
    }
  });
  sock.on('close', () => { c.closed = true; });
  sock.on('error', () => {});
  c.send = (m) => sock.write(typeof m === 'string' ? m : JSON.stringify(m) + '\n');
  // generous limits, for a loaded machine; cleared, so that they never keep a finished test waiting
  const within = (ms, what, arm) => new Promise((res, rej) => {
    const timer = setTimeout(() => rej(new Error(what)), ms);
    arm((v) => { clearTimeout(timer); res(v); });
  });
  c.next = () => c.msgs.length ? Promise.resolve(c.msgs.shift())
    : within(30_000, 'timed out waiting for a message', (done) => c.waiters.push(done));
  c.waitClosed = () => c.closed ? Promise.resolve() : within(30_000, 'not closed', (done) => sock.once('close', done));
  // the relay has read everything this client said once its pong is back
  c.heard = async () => { c.send({ t: 'ping' }); while ((await c.next()).t !== 'pong'); };
  await new Promise((r) => sock.once('connect', r));
  s.clients.push(c);
  return c;
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

test('rooms per address: the limit refuses the next create, a room that closes frees the count', async () => {
  const s = await start({ maxRoomsPerIp: 2 });
  const a = await connect(s);
  a.send({ t: 'create' });
  assert.equal((await a.next()).t, 'joined');
  const b = await connect(s);
  b.send({ t: 'create' });
  assert.equal((await b.next()).t, 'joined');
  const c = await connect(s);
  c.send({ t: 'create' });
  const e = await c.next();
  assert.equal(e.t, 'error');
  assert.equal(e.code, 'too_many_rooms');
  assert.ok(!c.closed, 'the connection stays');
  b.send({ t: 'leave' }); // the host leaves: its room closes
  await sleep(50);
  c.send({ t: 'create' });
  assert.equal((await c.next()).t, 'joined');
  await s.stop();
});

test('connections per address: past the limit the newcomer is told and closed, the others are not touched', async () => {
  const s = await start({ maxConnsPerIp: 3 });
  const ok = [await connect(s), await connect(s), await connect(s)];
  const extra = await connect(s);
  const e = await extra.next();
  assert.equal(e.code, 'too_many_connections');
  await extra.waitClosed();
  ok[0].send({ t: 'ping' });
  assert.equal((await ok[0].next()).t, 'pong');
  ok[1].sock.destroy(); // a slot frees
  await sleep(50);
  const again = await connect(s);
  again.send({ t: 'ping' });
  assert.equal((await again.next()).t, 'pong');
  await s.stop();
});

test('the loopback address is exempt from the per-address limits unless asked', async () => {
  const s = await start({ maxRoomsPerIp: 1, maxConnsPerIp: 1, badJoinsMax: 1, exemptLoopback: true });
  for (let i = 0; i < 3; i++) {
    const a = await connect(s);
    a.send({ t: 'create' });
    assert.equal((await a.next()).t, 'joined');
  }
  const g = await connect(s);
  for (let i = 0; i < 4; i++) { g.send({ t: 'join', room: 'ZZZZ' }); assert.equal((await g.next()).code, 'no_such_room'); }
  await s.stop();
});

test('messages a second: a flood is cut with rate_limited, a steady sender under the rate is not', async () => {
  const s = await start({ maxMsgPerSec: 50 });
  const steady = await connect(s);
  const flood = await connect(s);
  flood.send('{"t":"ping"}\n'.repeat(250)); // a burst of 5x the rate in one go: over the 2x budget
  let last;
  for (let i = 0; i < 300; i++) { last = await flood.next(); if (last.t === 'error') break; }
  assert.equal(last.code, 'rate_limited');
  await flood.waitClosed();
  for (let i = 0; i < 30; i++) { steady.send({ t: 'ping' }); assert.equal((await steady.next()).t, 'pong'); await sleep(10); } // about 100/s sent... bursts refill
  assert.ok(!steady.closed);
  await s.stop();
});

test('a flood in one room leaves the partner and other rooms working', async () => {
  const s = await start({ maxMsgPerSec: 50 });
  const a = await connect(s);
  a.send({ t: 'create' });
  const code = (await a.next()).room;
  const b = await connect(s);
  b.send({ t: 'join', room: code });
  await b.next(); await a.next();
  const other = await connect(s);
  other.send({ t: 'create' });
  await other.next();
  a.send('{"t":"pos","x":1}\n'.repeat(400));
  await a.waitClosed();
  const seen = [];
  await sleep(100);
  seen.push(...b.msgs);
  assert.ok(seen.some((m) => m.t === 'peer_left'), 'the partner is told the flooder dropped');
  other.send({ t: 'ping' });
  assert.equal((await other.next()).t, 'pong');
  await s.stop();
});

test('message size: a line over the cap closes the connection, one under it passes with its room intact', async () => {
  const s = await start({ maxLine: 2000 });
  const { a, b } = await (async () => {
    const a = await connect(s);
    a.send({ t: 'create' });
    const code = (await a.next()).room;
    const b = await connect(s);
    b.send({ t: 'join', room: code });
    await b.next(); await a.next();
    return { a, b };
  })();
  a.send({ t: 'blob', d: 'x'.repeat(1500) });
  assert.equal((await b.next()).t, 'blob');
  a.send({ t: 'blob', d: 'x'.repeat(3000) });
  assert.equal((await a.next()).code, 'line_too_long');
  await a.waitClosed();
  // a huge chunk with no newline at all
  const c = await connect(s);
  c.send('y'.repeat(5000));
  assert.equal((await c.next()).code, 'line_too_long');
  await c.waitClosed();
  await s.stop();
});

test('an idle room (seats connected, only pings) disconnects them after roomIdleMs, tells them and keeps the room; a busy one is not', async (t) => {
  t.mock.timers.enable({ apis: ['setInterval', 'Date'], now: Date.now() }); // the relay's clock and sweeps are the test's
  const s = await start({ roomIdleMs: 400 });
  const mk = async () => {
    const a = await connect(s);
    a.send({ t: 'create' });
    const code = (await a.next()).room;
    const b = await connect(s);
    b.send({ t: 'join', room: code });
    await b.next(); await a.next();
    return { a, b, code };
  };
  const idle = await mk();
  const busy = await mk();
  for (let ms = 0; ms < 1200 && !idle.a.closed; ms += 100) {
    idle.a.send({ t: 'ping' }); // keepalives do not count as play
    busy.a.send({ t: 'pos', x: 1 });
    assert.equal((await busy.b.next()).t, 'pos');
    await busy.a.heard();
    t.mock.timers.tick(100);
    await sleep(10); // what a sweep closed reaches the client
  }
  await idle.a.waitClosed();
  await idle.b.waitClosed();
  assert.ok(idle.a.msgs.concat(idle.b.msgs).some((m) => m.code === 'room_idle'));
  assert.ok(s.rooms.has(idle.code), 'kept, empty, for its players');
  assert.ok(s.rooms.has(busy.code));
  await busy.a.heard();
  await busy.b.heard();
  assert.ok(!busy.a.closed && !busy.b.closed);
  await s.stop();
});

test('a room put away as idle comes back with its secrets and pending deliveries', async () => {
  const s = await start({ roomIdleMs: 300 });
  const a = await connect(s);
  a.send({ t: 'create', v: 4 });
  const host = await a.next();
  const b = await connect(s);
  b.send({ t: 'join', room: host.room, v: 4 });
  const guest = await b.next(); await a.next();
  b.send({ t: 'hi', q: 0 });
  a.send({ t: 'gf', k: 1 });
  assert.equal((await b.next()).id, 1);
  await a.waitClosed();
  await b.waitClosed();
  assert.equal(a.msgs.at(-1).code, 'room_idle');
  const back = await connect(s);
  back.send({ t: 'join', room: host.room, seat: 1, v: 4, k: guest.vk });
  assert.deepEqual(await back.next(), { t: 'joined', room: host.room, host: false, peer: false, saved: 0, vk: guest.vk });
  back.send({ t: 'hi', q: 0 });
  assert.equal((await back.next()).id, 1);
  const again = await connect(s);
  again.send({ t: 'join', room: host.room, seat: 0, v: 4, k: host.vk });
  assert.equal((await again.next()).host, true);
  await s.stop();
});

test('a room put away as idle still counts for its address and can make way once empty long enough', async () => {
  const s = await start({ roomIdleMs: 150, maxRoomsPerIp: 1, roomSpareMs: 200 });
  const a = await connect(s);
  a.send({ t: 'create' });
  const { room } = await a.next();
  await a.waitClosed();
  const b = await connect(s);
  b.send({ t: 'create' });
  assert.equal((await b.next()).code, 'too_many_rooms');
  await sleep(300);
  b.send({ t: 'create' });
  assert.equal((await b.next()).t, 'joined');
  assert.ok(!s.rooms.has(room));
  await s.stop();
});

test('the idle limit of a room is two hours and an empty room is kept a day', () => {
  assert.equal(LIMITS.roomIdleMs, 2 * 3600_000);
  assert.equal(ROOM_TTL_MS, 24 * 3600_000);
});

test('an empty room (players dropped) is not closed by the idle rule: its own time to live rules', async () => {
  const s = await start({ roomIdleMs: 200 });
  const a = await connect(s);
  a.send({ t: 'create' });
  const code = (await a.next()).room;
  a.sock.destroy();
  await sleep(600);
  assert.ok(s.rooms.has(code));
  await s.stop();
});

test('room-code guessing: past the wrong codes allowed every join from the address is refused, even a right one, then it recovers', async () => {
  const s = await start({ badJoinsMax: 3, badJoinsWindowMs: 500 });
  const host = await connect(s);
  host.send({ t: 'create' });
  const code = (await host.next()).room;
  const g = await connect(s);
  for (let i = 0; i < 3; i++) { g.send({ t: 'join', room: 'AAA' + i }); assert.equal((await g.next()).code, 'no_such_room'); }
  g.send({ t: 'join', room: 'AAA9' });
  assert.equal((await g.next()).code, 'too_many_attempts');
  g.send({ t: 'join', room: code }); // the right code does not get through while throttled
  assert.equal((await g.next()).code, 'too_many_attempts');
  assert.ok(!g.closed);
  await sleep(650);
  g.send({ t: 'join', room: code });
  assert.equal((await g.next()).t, 'joined');
  await s.stop();
});

test('room-code guessing: the viewer channel counts in the same limit', async () => {
  const s = await start({ badJoinsMax: 3, badJoinsWindowMs: 500 });
  const host = await connect(s);
  host.send({ t: 'create' });
  const code = (await host.next()).room;
  const g = await connect(s);
  for (let i = 0; i < 2; i++) { g.send({ t: 'view', room: 'AAA' + i, seat: 0 }); assert.equal((await g.next()).code, 'no_such_room'); }
  g.send({ t: 'join', room: 'AAA2' });
  assert.equal((await g.next()).code, 'no_such_room');
  g.send({ t: 'view', room: 'AAA3', seat: 0 });
  assert.equal((await g.next()).code, 'too_many_attempts');
  g.send({ t: 'view', room: code, seat: 0 });
  assert.equal((await g.next()).code, 'too_many_attempts');
  await sleep(650);
  g.send({ t: 'view', room: code, seat: 0 });
  assert.equal((await g.next()).t, 'viewing');
  await s.stop();
});

test('rooms per address: an abandoned room makes way at the cap, one in use, recent or with deliveries waiting does not', async () => {
  const s = await start({ maxRoomsPerIp: 2, roomSpareMs: 1000 });
  const drop = async (gift) => { // a room whose app was closed without leaving; gift: something waits in it for the other player
    const c = await connect(s);
    c.send({ t: 'create' });
    const { room } = await c.next();
    if (gift) { c.send({ t: 'gf', k: 1 }); await sleep(30); }
    c.sock.destroy();
    await sleep(30);
    return room;
  };
  const create = async () => { const c = await connect(s); c.send({ t: 'create' }); return c.next(); };
  const kept = await drop(true);
  const spare = await drop(false);
  assert.equal((await create()).code, 'too_many_rooms', 'left a moment ago: its player may be coming back');
  await sleep(1050);
  const wrong = await connect(s);
  wrong.send({ t: 'create', n: 7 });
  assert.equal((await wrong.next()).code, 'bad_message');
  assert.ok(s.rooms.has(spare), 'a refused request makes no room, so none makes way');
  assert.equal((await create()).t, 'joined');
  assert.ok(s.rooms.has(kept) && !s.rooms.has(spare));
  assert.equal((await create()).code, 'too_many_rooms');
  await s.stop();
});

test('the per-address limits count an IPv6 home (its /64) as one address', () => {
  assert.equal(addressKey('203.0.113.7'), '203.0.113.7');
  assert.equal(addressKey('::ffff:203.0.113.7'), '203.0.113.7');
  assert.equal(addressKey('::1'), '::1');
  assert.equal(addressKey('2001:db8:1:2:aaaa:bbbb:cccc:dddd'), addressKey('2001:db8:1:2::5'));
  assert.equal(addressKey('2001:db8::5'), '2001:db8:0:0::/64');
  assert.notEqual(addressKey('2001:db8:1:2::5'), addressKey('2001:db8:1:3::5'));
  assert.equal(addressKey('fe80::1%eth0'), 'fe80:0:0:0::/64');
  assert.equal(addressKey(undefined), '');
});

test('right joins do not count as guesses', async () => {
  const s = await start({ badJoinsMax: 2 });
  const host = await connect(s);
  host.send({ t: 'create' });
  const code = (await host.next()).room;
  for (let i = 0; i < 5; i++) { // five right joins in a row (each guest leaves) never trip a limit of two wrong codes
    const g = await connect(s);
    g.send({ t: 'join', room: code });
    assert.equal((await g.next()).t, 'joined');
    g.send({ t: 'leave' });
    g.sock.destroy();
    await sleep(30);
  }
  await s.stop();
});

test('malformed input is refused cleanly and never crashes the relay', async () => {
  const s = await start({ badMessagesMax: 5 });
  const a = await connect(s);
  const junk = ['{', '}', '[]', '"x"', 'null', '123', '{"t":5}', '{"t":null}', '\u0000\u0001', '{"t":"join","room":{"a":1}}', '{"t":"join","room":["A"]}',
    '{"t":"view","room":{},"seat":"x"}', '{"t":"create","n":"3"}', '{"t":"create","n":[2]}', '{"t":"gf","to":{}}', '{"t":"hi","n":{}}', '{"t":"__proto__","__proto__":{"x":1}}',
    '{"t":"join","room":"ABCD","seat":-1}', '{"t":"fr"}', '{"t":"voice"}', '{"t":"sd","n":"a","q":[]}'];
  for (const j of junk) {
    a.send(j + '\n');
    a.send({ t: 'ping' }); // the connection must still answer after each one (a good line resets the malformed count)
    for (;;) { const m = await a.next(); if (m.t === 'pong') break; assert.equal(m.t, 'error', j); }
  }
  assert.ok(!a.closed);
  // 5 malformed lines in a row: dropped
  const b = await connect(s);
  b.send('nope\n'.repeat(5));
  await b.waitClosed();
  assert.ok(b.msgs.some((m) => m.code === 'too_many_bad_messages'));
  // the relay is still up
  const c = await connect(s);
  c.send({ t: 'create' });
  assert.equal((await c.next()).t, 'joined');
  await s.stop();
});

test('a half line then a drop, binary noise and many tiny chunks leave the relay up', async () => {
  const s = await start();
  const a = await connect(s);
  a.sock.write('{"t":"cre');
  a.sock.destroy();
  const b = await connect(s);
  b.sock.write(Buffer.from([0xff, 0xfe, 0xc3, 0x28, 0x0a, 0x80, 0x0a]));
  assert.equal((await b.next()).t, 'error'); // two broken lines: two refusals
  assert.equal((await b.next()).t, 'error');
  for (const ch of '{"t":"create"}\n') b.sock.write(ch);
  assert.equal((await b.next()).t, 'joined');
  await s.stop();
});

test('defaults are set and the limits can be turned off with 0', async () => {
  assert.ok(LIMITS.maxRoomsPerIp > 0 && LIMITS.maxMsgPerSec > 0 && LIMITS.roomIdleMs > 0 && LIMITS.badJoinsMax > 0);
  const s = await start({ maxRoomsPerIp: 0, maxConnsPerIp: 0, maxMsgPerSec: 0, badJoinsMax: 0, badMessagesMax: 0, roomIdleMs: 0 });
  const g = await connect(s);
  for (let i = 0; i < 40; i++) g.send({ t: 'join', room: 'ZZZ' + (i % 10) });
  for (let i = 0; i < 40; i++) assert.equal((await g.next()).code, 'no_such_room');
  for (let i = 0; i < 8; i++) {
    const a = await connect(s);
    a.send({ t: 'create' });
    assert.equal((await a.next()).t, 'joined');
  }
  await s.stop();
});

// Relay hardening: a client that never confirms its deliveries, or a peer that never reads, cannot grow the relay without bound.
async function pairRoom(s) {
  const a = await connect(s);
  a.send({ t: 'create' });
  const code = (await a.next()).room;
  const b = await connect(s);
  b.send({ t: 'join', room: code });
  await b.next();
  await a.next(); // peer_joined
  return { a, b, code };
}

test('gf queue: a sender that floods deliveries nobody confirms is closed once the seat holds maxQueueItems', async () => {
  const s = await start({ maxQueueItems: 50, maxLine: 65536, statsMs: 0 });
  const { a, b } = await pairRoom(s);
  for (let i = 0; i < 80; i++) a.send({ t: 'gf', k: 1, i, n: 1 });
  await a.waitClosed();
  const [room] = s.rooms.values();
  assert.ok(room.q[1].length <= 50, `queue holds ${room.q[1].length}`);
  assert.equal(s.stats?.queueDrops ?? 1, 1);
  assert.ok(b.sock && !b.closed, 'the honest receiver keeps its connection');
});

test('gf queue: a byte cap holds even when the item count is small', async () => {
  const s = await start({ maxQueueItems: 0, maxQueueBytes: 20_000, statsMs: 0 });
  const { a } = await pairRoom(s);
  const big = 'x'.repeat(5000);
  for (let i = 0; i < 10; i++) a.send({ t: 'gf', k: 1, d: big });
  await a.waitClosed();
  const [room] = s.rooms.values();
  const bytes = room.q[1].reduce((n, it) => n + JSON.stringify(it).length + 1, 0);
  assert.ok(bytes <= 20_000, `queue holds ${bytes} bytes`);
});

test('gf queue: an honest pair that confirms with sd is never cut, however long it plays', async () => {
  const s = await start({ maxQueueItems: 20, statsMs: 0 });
  const { a, b } = await pairRoom(s);
  b.send({ t: 'hi', q: 0 });
  for (let round = 0; round < 10; round++) {
    for (let i = 0; i < 10; i++) { a.send({ t: 'gf', k: 1, i }); await b.next(); }
    b.send({ t: 'sd', n: round + 1, q: (round + 1) * 10 });
    await sleep(20);
  }
  assert.ok(!a.closed && !b.closed);
  assert.equal([...s.rooms.values()][0].q[1].length, 0);
});

test('socket backlog: a receiver that never reads is closed past maxBacklogBytes, the sender stays and the seat is kept', async () => {
  // no byte rate: where the system buffers hold more than its burst, it would cut the sender before anything waits here
  const s = await start({ maxBacklogBytes: 200_000, maxBytesPerSec: 0, maxQueueItems: 0, maxQueueBytes: 0, statsMs: 0 });
  const { a, b } = await pairRoom(s);
  b.sock.pause();
  const big = 'x'.repeat(30_000);
  for (let i = 0; i < 4000 && !b.sock.destroyed; i++) {
    a.send({ t: 'move', d: big });
    if (i % 20 === 0) await sleep(5);
    // the server side is what closes; the client sees it when it resumes reading
    if (s.stats.backlogDrops) break;
  }
  assert.equal(s.stats.backlogDrops, 1);
  assert.ok(!a.closed, 'the sender is not cut');
  const [room] = s.rooms.values();
  assert.equal(room.seats[1], null, 'the slow seat was released (kept for its return)');
});

test('counters line: one line with rooms, seats and drops, and no address or room code', async () => {
  const lines = [];
  const s = await start({ log: (m) => lines.push(m), statsMs: 0 });
  const { code } = await pairRoom(s);
  s.report();
  const l = lines.find((x) => x.startsWith('stats '));
  assert.match(l, /rooms=1 seats=2 views=0 voice_slots=0/);
  assert.match(l, /drops_queue=0 drops_backlog=0 drops_rate=0/);
  assert.ok(!l.includes(code) && !/\d+\.\d+\.\d+\.\d+/.test(l) && !l.includes('127.0.0.1'));
});

test('code guessing: the log line names no address and the rate limit still refuses', async () => {
  const lines = [];
  const s = await start({ log: (m) => lines.push(m), badJoinsMax: 2, statsMs: 0 });
  const a = await connect(s);
  for (let i = 0; i < 3; i++) { a.send({ t: 'join', room: 'ZZZ' + i }); await a.next(); }
  a.send({ t: 'join', room: 'ABCD' });
  assert.equal((await a.next()).code, 'too_many_attempts');
  const l = lines.find((x) => /guessing/.test(x));
  assert.ok(l && !l.includes('127.0.0.1'));
});

test('MAX_ROOMS: the maxRooms option sets the cap (server_busy past it)', async () => {
  const s = await start({ maxRooms: 1, maxRoomsPerIp: 0, statsMs: 0 });
  const a = await connect(s);
  a.send({ t: 'create' });
  await a.next();
  const b = await connect(s);
  b.send({ t: 'create' });
  assert.equal((await b.next()).code, 'server_busy');
});

test('homes that share a carrier address fit: 64 rooms, 256 connections, 20 wrong codes a minute by default', async () => {
  const s = await start({ statsMs: 0 });
  const ask = async (m) => { const c = await connect(s); c.send(m); return c.next(); };
  for (let i = 0; i < 64; i++) assert.equal((await ask({ t: 'create' })).t, 'joined', `room ${i + 1}`);
  assert.equal((await ask({ t: 'create' })).code, 'too_many_rooms');
  while (s.clients.length < 256) await connect(s);
  const over = await connect(s);
  assert.equal((await over.next()).code, 'too_many_connections');
  const c = s.clients[255];
  for (let i = 0; i < 20; i++) { c.send({ t: 'join', room: 'ZZZZZZZZ' }); assert.equal((await c.next()).code, 'no_such_room', `code ${i + 1}`); }
  c.send({ t: 'join', room: 'ZZZZZZZZ' });
  assert.equal((await c.next()).code, 'too_many_attempts');
  await s.stop();
});

test('a connection in no room and watching none is closed after noRoomMs, pings or not, without a word', async (t) => {
  t.mock.timers.enable({ apis: ['setInterval', 'Date'], now: Date.now() }); // the relay's clock and sweeps are the test's
  const s = await start({ noRoomMs: 300 });
  const host = await connect(s);
  host.send({ t: 'create', v: 4 });
  const h = await host.next();
  const viewer = await connect(s);
  viewer.send({ t: 'view', room: h.room, seat: 0 });
  assert.equal((await viewer.next()).t, 'viewing');
  const loose = await connect(s);
  const pong = async (c) => { c.send({ t: 'ping' }); await sleep(10); }; // no reply awaited: it may be closed by now
  const step = async (ms) => { t.mock.timers.tick(ms); await sleep(10); };
  for (let ms = 0; ms < 300; ms += 50) { // every ping is answered, and none of them earns more time
    for (const c of [host, viewer, loose]) { c.send({ t: 'ping' }); await sleep(10); }
    await step(50);
  }
  for (let ms = 0; ms < 300 && !loose.closed; ms += 50) await step(50);
  await loose.waitClosed();
  assert.ok(loose.msgs.length && loose.msgs.every((m) => m.t === 'pong'), 'no error: the client has nothing to show');
  for (let ms = 0; ms < 300; ms += 50) await step(50);
  host.msgs.length = 0;
  viewer.msgs.length = 0;
  await host.heard();
  await viewer.heard();
  assert.ok(!host.closed && !viewer.closed);
  const left = Date.now();
  host.send({ t: 'leave' }); // out of the room on purpose: the time counts from now
  await host.heard();
  while (!host.closed && Date.now() - left < 1000) { await pong(host); await step(50); }
  await host.waitClosed();
  assert.ok(Date.now() - left >= 250);
  await s.stop();
});

test('the time without a room is a minute, and never longer than the silent-connection limit', async (t) => {
  assert.equal(LIMITS.noRoomMs, 60_000);
  const s = await start({ idleMs: 250 });
  const c = await connect(s);
  const beat = setInterval(() => { if (!c.closed) c.send({ t: 'ping' }); }, 50);
  t.after(() => clearInterval(beat));
  await c.waitClosed();
  await s.stop();
});

test('a public relay with loopback exempt says so once: behind a local proxy everybody would be loopback', () => {
  const warnings = (opts) => { const lines = []; createServer({ statsMs: 0, ...opts, log: (m) => lines.push(m) }); return lines.filter((l) => l.includes('EXEMPT_LOOPBACK')).length; };
  assert.equal(warnings({ codeLength: 6 }), 1);
  assert.equal(warnings({ requireViewKey: true }), 1);
  assert.equal(warnings({}), 0, 'a home relay');
  assert.equal(warnings({ codeLength: 6, requireViewKey: true, exemptLoopback: false }), 0);
});

test('a full delivery queue closes only the sender: the room, its other seat and what waits there stay', async () => {
  const s = await start({ maxQueueItems: 3 });
  const a = await connect(s);
  a.send({ t: 'create', v: 4 });
  const host = await a.next();
  const b = await connect(s);
  b.send({ t: 'join', room: host.room, v: 4 });
  const guest = await b.next(); await a.next();
  for (let i = 0; i < 4; i++) a.send({ t: 'gf', k: i });
  await a.waitClosed();
  assert.equal(a.msgs.at(-1).code, 'queue_full');
  await sleep(30);
  assert.ok(s.rooms.has(host.room));
  assert.ok(!b.closed, 'the other player stays seated');
  assert.equal(s.rooms.get(host.room).q[1].length, 3);
  b.send({ t: 'hi', q: 0 });
  const back = await connect(s);
  back.send({ t: 'join', room: host.room, seat: 0, v: 4, k: host.vk });
  assert.equal((await back.next()).t, 'joined');
  assert.ok(guest.vk && !b.closed);
  await s.stop();
});
