// SPDX-License-Identifier: GPL-3.0-or-later

// Core relay tests: pair rooms, joining and rejoining a seat, deliveries (`gf`/`hi`/`sd`), expiry and framing. Run against both relays:
//   node --test server/server.test.mjs        COOP_RELAY=godot node --test server/server.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { startRelay, RELAY } from './relay-under-test.mjs';

// The Node relay, or the portal's GDScript relay with COOP_RELAY=godot (relay-under-test.mjs)
async function start(opts) {
  const s = await startRelay(opts);
  const stop = s.stop;
  s.clients = [];
  s.stop = async () => {
    for (const c of s.clients) c.sock.destroy();
    await stop();
  };
  return s;
}

// Test client: stores the messages received and lets you wait for the next one.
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
  c.next = () => c.msgs.length ? Promise.resolve(c.msgs.shift())
    : new Promise((res, rej) => { // generous, for a loaded machine; cleared so that it never keeps a finished test waiting
      const timer = setTimeout(() => rej(new Error('timed out waiting for a message')), 30_000);
      c.waiters.push((m) => { clearTimeout(timer); res(m); });
    });
  await new Promise((r) => sock.once('connect', r));
  s.clients.push(c);
  return c;
}

// waits for the fact, not for a time that a busy machine can overrun
async function until(f, what) {
  for (let i = 0; !f(); i++) {
    assert.ok(i < 3000, what);
    await new Promise((r) => setTimeout(r, 10));
  }
}

async function room(s) {
  const a = await connect(s);
  a.send({ t: 'create' });
  const j = await a.next();
  const b = await connect(s);
  b.send({ t: 'join', room: j.room });
  assert.equal((await b.next()).t, 'joined');
  assert.equal((await a.next()).t, 'peer_joined');
  return { a, b, code: j.room };
}

test('create returns a short code and the host', async () => {
  const s = await start();
  const a = await connect(s);
  a.send({ t: 'create' });
  const j = await a.next();
  assert.equal(j.t, 'joined');
  assert.match(j.room, /^[A-HJ-NP-Z2-9]{4}$/);
  assert.equal(j.host, true);
  assert.equal(j.peer, false);
  await s.stop();
});

test('join enters, notifies the host and the code is case-insensitive', async () => {
  const s = await start();
  const a = await connect(s);
  a.send({ t: 'create' });
  const { room: code } = await a.next();
  const b = await connect(s);
  b.send({ t: 'join', room: ` ${code.toLowerCase()} ` });
  const j = await b.next();
  assert.deepEqual([j.t, j.room, j.host, j.peer], ['joined', code, false, true]);
  assert.equal((await a.next()).t, 'peer_joined');
  await s.stop();
});

test('a join without a room code is refused by a normal relay', async () => {
  const s = await start();
  const { a } = await room(s);
  const c = await connect(s);
  c.send({ t: 'join', room: '' });
  assert.equal((await c.next()).code, 'no_such_room');
  c.send({ t: 'join' });
  assert.equal((await c.next()).code, 'no_such_room');
  assert.equal(a.msgs.length, 0);
  await s.stop();
});

// The Local game's relay (scan the host's QR, no code to type): only the portal's relay has this mode
test('single-room mode: a join without a code enters the only room, and only while there is exactly one', { skip: RELAY === 'node' && 'portal relay only' }, async () => {
  const s = await start({ singleRoom: true });
  const c0 = await connect(s);
  c0.send({ t: 'join', room: '' });
  assert.equal((await c0.next()).code, 'no_such_room'); // no room yet
  const a = await connect(s);
  a.send({ t: 'create' });
  const { room: code } = await a.next();
  const b = await connect(s);
  b.send({ t: 'join', room: '' });
  const j = await b.next();
  assert.deepEqual([j.t, j.room, j.host, j.peer], ['joined', code, false, true]);
  assert.equal((await a.next()).t, 'peer_joined');
  c0.send({ t: 'join' }); // no "room" field at all
  assert.equal((await c0.next()).code, 'room_full'); // the only room already has two
  const d = await connect(s);
  d.send({ t: 'create' }); // a second room: "the only room" no longer means anything
  await d.next();
  const e = await connect(s);
  e.send({ t: 'join', room: '' });
  assert.equal((await e.next()).code, 'no_such_room');
  await s.stop();
});

// The host leaves its game (its connection drops: the room is kept empty for it to return) and later starts another: the joining
// phone must not see "no room" for ever, and must not be let into a room nobody is in.
test('single-room mode: a room its players dropped from is not the game', { skip: RELAY === 'node' && 'portal relay only' }, async () => {
  const s = await start({ singleRoom: true });
  const a = await connect(s);
  a.send({ t: 'create' });
  await a.next();
  a.sock.destroy(); // dropped, not "leave": the empty room stays
  await new Promise((r) => setTimeout(r, 300));
  const j0 = await connect(s);
  j0.send({ t: 'join', room: '' });
  assert.equal((await j0.next()).code, 'no_such_room'); // the host is not in a game
  const h = await connect(s);
  h.send({ t: 'create' }); // the host enters a game again: a second room, the first one empty
  const { room: live } = await h.next();
  const j1 = await connect(s);
  j1.send({ t: 'join', room: '' });
  const j = await j1.next();
  assert.deepEqual([j.t, j.room, j.host, j.peer], ['joined', live, false, true]); // peer: the host is there
  assert.equal((await h.next()).t, 'peer_joined');
  await s.stop();
});

test('messages are forwarded as is to the other player, in both directions', async () => {
  const s = await start();
  const { a, b } = await room(s);
  a.send({ t: 'pos', x: 3, y: -1, extra: { n: [1, 2] } });
  assert.deepEqual(await b.next(), { t: 'pos', x: 3, y: -1, extra: { n: [1, 2] } });
  b.send({ t: 'flags', f: [[2151, 1]] });
  assert.deepEqual(await a.next(), { t: 'flags', f: [[2151, 1]] });
  await s.stop();
});

test('a room admits at most two players', async () => {
  const s = await start();
  const { code } = await room(s);
  const c = await connect(s);
  c.send({ t: 'join', room: code });
  const e = await c.next();
  assert.deepEqual([e.t, e.code], ['error', 'room_full']);
  await s.stop();
});

test('missing room, message without a room and double join give an error without disconnecting', async () => {
  const s = await start();
  const a = await connect(s);
  a.send({ t: 'join', room: 'ZZZZ' });
  assert.equal((await a.next()).code, 'no_such_room');
  a.send({ t: 'pos', x: 1 });
  assert.equal((await a.next()).code, 'not_in_room');
  a.send({ t: 'create' });
  await a.next();
  a.send({ t: 'create' });
  assert.equal((await a.next()).code, 'already_in_room');
  a.send({ t: 'ping' });
  assert.equal((await a.next()).t, 'pong');
  await s.stop();
});

// A phone that goes from Wi-Fi to mobile data leaves a connection nobody closed: the relay still holds its seat, and what it forwards
// to it keeps that connection open. Its player comes back by a new one.
test('a seat whose connection went silent goes back to the player who names it, and to nobody else', async (t) => {
  // The Node relay is in this process and takes its clock from the test; the Godot one only has the real one
  if (RELAY === 'node') t.mock.timers.enable({ apis: ['Date'], now: Date.now() });
  const pass = (ms) => (RELAY === 'node' ? t.mock.timers.tick(ms) : new Promise((r) => setTimeout(r, ms)));
  const s = await start({ seatSilentMs: 400 });
  const { a, b, code } = await room(s);
  let gone = false;
  a.sock.on('close', () => { gone = true; });
  const early = await connect(s);
  a.send({ t: 'ping' });
  assert.equal((await a.next()).t, 'pong');
  early.send({ t: 'join', room: code, seat: 0 });
  assert.equal((await early.next()).code, 'room_full', 'heard a moment ago: the seat is taken');
  for (let i = 0; i < 6; i++) {
    b.send({ t: 'pos', g: 0, m: 9, x: i, y: 1, d: 1 });
    assert.equal((await a.next()).x, i); // the relay has read it
    await pass(100);
  }
  const other = await connect(s);
  other.send({ t: 'join', room: code });
  assert.equal((await other.next()).code, 'room_full', 'a join that names no seat frees none');
  other.send({ t: 'join', room: code, seat: 1 });
  assert.equal((await other.next()).code, 'room_full', 'the partner is talking: its seat is safe');
  const a2 = await connect(s);
  a2.send({ t: 'join', room: code, seat: 0 });
  const j = await a2.next();
  assert.equal(j.t, 'joined');
  assert.equal(j.host, true);
  assert.equal((await b.next()).t, 'peer_left');
  assert.equal((await b.next()).t, 'peer_joined');
  await until(() => gone, 'the old connection is closed');
  assert.ok(gone, 'the old connection is closed');
  a2.send({ t: 'pos', g: 0, m: 9, x: 5, y: 5, d: 1 });
  assert.equal((await b.next()).x, 5);
  // the app closed and opened again names its seat with `was` (the portal keeps it)
  for (let i = 0; i < 6; i++) {
    a2.send({ t: 'pos', g: 0, m: 9, x: i, y: 1, d: 1 });
    assert.equal((await b.next()).x, i);
    await pass(100);
  }
  const b2 = await connect(s);
  b2.send({ t: 'join', room: code, was: 1 });
  const back = await b2.next();
  assert.equal(back.t, 'joined');
  assert.equal(back.host, false);
  await s.stop();
});

test('two apps closed and opened again get their own seats back, whoever comes first', async () => {
  const s = await start();
  const { a, b, code } = await room(s);
  a.sock.destroy();
  b.sock.destroy();
  await new Promise((r) => setTimeout(r, 200));
  const b2 = await connect(s);
  b2.send({ t: 'join', room: code, was: 1 });
  assert.equal((await b2.next()).host, false, 'the guest first: the host seat waits');
  const a2 = await connect(s);
  a2.send({ t: 'join', room: code, was: 0 });
  assert.equal((await a2.next()).host, true);
  await s.stop();
});

test('a dropped player keeps the seat and comes back to it; the room waits empty; leave on purpose promotes and closes', async () => {
  const s = await start();
  const { a, b, code } = await room(s);
  a.sock.destroy();
  assert.equal((await b.next()).t, 'peer_left');
  // a drop: no promotion, the seat waits for its player
  const a2 = await connect(s);
  a2.send({ t: 'join', room: code, seat: 0 });
  const j = await a2.next();
  assert.equal(j.t, 'joined');
  assert.equal(j.host, true);
  assert.equal((await b.next()).t, 'peer_joined');
  // both drop: the room is kept for them
  a2.sock.destroy();
  assert.equal((await b.next()).t, 'peer_left');
  b.sock.destroy();
  await new Promise((r) => setTimeout(r, 50));
  assert.ok(s.rooms.has(code));
  const b2 = await connect(s);
  b2.send({ t: 'join', room: code, seat: 1 });
  assert.equal((await b2.next()).host, false);
  const a3 = await connect(s);
  a3.send({ t: 'join', room: code });
  assert.equal((await a3.next()).host, true);
  assert.equal((await b2.next()).t, 'peer_joined');
  // the host leaves on purpose: the other becomes host and the room closes when it leaves too
  a3.send({ t: 'leave' });
  const left = await b2.next();
  assert.deepEqual(left, { t: 'peer_left', quit: true });
  assert.equal((await b2.next()).t, 'promoted');
  b2.send({ t: 'leave' });
  await new Promise((r) => setTimeout(r, 50));
  assert.equal(s.rooms.size, 0);
  await s.stop();
});

test('an empty room expires after its time to live', async () => {
  const s = await start({ roomTtlMs: 20 });
  const { a, b, code } = await room(s);
  a.sock.destroy(); b.sock.destroy();
  await new Promise((r) => setTimeout(r, 60));
  const c = await connect(s);
  c.send({ t: 'join', room: code });
  assert.equal((await c.next()).code, 'no_such_room');
  await s.stop();
});

test('deliveries: ids per destination, kept until the joint save, resent on hi, dropped when the sender reloads', async () => {
  const s = await start();
  const { a, b, code } = await room(s);
  b.send({ t: 'hi', n: 0, q: 0 });
  assert.equal((await a.next()).t, 'hi');
  a.send({ t: 'gf', item: 1, b: 2 });
  a.send({ t: 'gf', item: 2, b: 3 });
  assert.deepEqual(await b.next(), { t: 'gf', item: 1, b: 2, id: 1 });
  assert.deepEqual(await b.next(), { t: 'gf', item: 2, b: 3, id: 2 });
  // b drops and comes back having applied only the first one
  b.sock.destroy();
  assert.equal((await a.next()).t, 'peer_left');
  const b2 = await connect(s);
  b2.send({ t: 'join', room: code, seat: 1 });
  assert.equal((await b2.next()).t, 'joined');
  assert.equal((await a.next()).t, 'peer_joined');
  b2.send({ t: 'hi', n: 3, q: 1 });
  assert.equal((await b2.next()).id, 2);
  assert.equal((await a.next()).t, 'hi');
  // a joint save that holds delivery 2: nothing left to resend
  b2.send({ t: 'sd', n: 4, q: 2 });
  assert.equal((await a.next()).t, 'sd');
  b2.send({ t: 'hi', n: 4, q: 0 });
  assert.equal((await a.next()).t, 'hi');
  b2.send({ t: 'ping' });
  assert.equal((await b2.next()).t, 'pong');
  // a sends from save 4 and reloads its save 4: what it sent after it never happened
  a.send({ t: 'gf', item: 3, b: 4 });
  assert.equal((await b2.next()).id, 3);
  a.send({ t: 'hi', n: 4, f: true });
  assert.equal((await b2.next()).t, 'hi');
  b2.send({ t: 'hi', n: 4, q: 0 });
  assert.equal((await a.next()).t, 'hi');
  b2.send({ t: 'ping' });
  assert.equal((await b2.next()).t, 'pong');
  assert.deepEqual(s.rooms.get(code).saved, [0, 4]);
  // a game that already applied ids up to 9 (another room): what comes next is numbered after it
  b2.send({ t: 'hi', n: 4, q: 9 });
  assert.equal((await a.next()).t, 'hi');
  a.send({ t: 'gf', item: 4, b: 4 });
  assert.equal((await b2.next()).id, 10);
  await s.stop();
});

test('a new room has no record of the pair: two games with joint saves meet and nothing goes back (the Local game relay starts empty)', async () => {
  const s = await start();
  const a = await connect(s);
  a.send({ t: 'create' });
  const ja = await a.next();
  assert.equal(ja.saved, 0);
  const b = await connect(s);
  b.send({ t: 'join', room: ja.room });
  const jb = await b.next();
  assert.equal(jb.saved, 0);
  assert.equal((await a.next()).t, 'peer_joined');
  // both games were loaded from joint save 3 and had applied deliveries up to 5 and 7 in another room
  a.send({ t: 'hi', l: 'aa', n: 3, f: true, q: 5 });
  b.send({ t: 'hi', l: 'bb', n: 3, f: true, q: 7 });
  assert.equal((await b.next()).l, 'aa'); // the hi are forwarded, nothing else comes back: no resend, no go-back order
  assert.equal((await a.next()).l, 'bb');
  a.send({ t: 'ping' });
  assert.equal((await a.next()).t, 'pong');
  b.send({ t: 'ping' });
  assert.equal((await b.next()).t, 'pong');
  // what is given from now on is numbered after what each game already has, and a joint save records the number
  a.send({ t: 'gf', item: 1, b: 3 });
  assert.equal((await b.next()).id, 8);
  b.send({ t: 'gf', item: 2, b: 3 });
  assert.equal((await a.next()).id, 6);
  a.send({ t: 'sd', n: 4, q: 6 });
  assert.equal((await b.next()).t, 'sd');
  b.send({ t: 'sd', n: 4, q: 8 });
  assert.equal((await a.next()).t, 'sd');
  assert.deepEqual(s.rooms.get(ja.room).saved, [4, 4]);
  await s.stop();
});

test('leave takes you out of the room without closing the connection', async () => {
  const s = await start();
  const { a, b } = await room(s);
  b.send({ t: 'leave' });
  assert.deepEqual(await a.next(), { t: 'peer_left', quit: true });
  b.send({ t: 'create' });
  assert.equal((await b.next()).t, 'joined');
  await s.stop();
});

test('broken JSON or without "t": error and the connection stays; split chunks and several per chunk are understood', async () => {
  const s = await start();
  const a = await connect(s);
  a.send('this is not JSON\n');
  assert.equal((await a.next()).code, 'bad_message');
  a.send('[1,2]\n{"x":1}\n');
  assert.equal((await a.next()).code, 'bad_message');
  assert.equal((await a.next()).code, 'bad_message');
  a.send('{"t":"pi');
  await new Promise((r) => setTimeout(r, 20));
  a.send('ng"}\n{"t":"create"}\n');
  assert.equal((await a.next()).t, 'pong');
  assert.equal((await a.next()).t, 'joined');
  await s.stop();
});

test('a line that is too long closes the connection', async () => {
  const s = await start({ maxLine: 200 });
  const a = await connect(s);
  a.send('x'.repeat(500));
  assert.equal((await a.next()).code, 'line_too_long');
  await until(() => a.closed, 'closed');
  assert.equal(a.closed, true);
  await s.stop();
});

test('an idle connection is closed', async () => {
  const s = await start({ idleMs: 100 });
  const a = await connect(s);
  await until(() => a.closed, 'closed');
  assert.equal(a.closed, true);
  await s.stop();
});

test('a delivery waits for the greeting, and in a room made again it is numbered after what the game already has', async () => {
  const s = await start();
  const { a, b } = await room(s);
  a.send({ t: 'gf', k: 1, i: 5 });
  a.send({ t: 'gf', k: 1, i: 6 });
  a.send({ t: 'pm', d: 'after' });
  assert.equal((await b.next()).t, 'pm', 'nothing given goes out before the hi');
  b.send({ t: 'hi', q: 50 });
  const first = await b.next();
  const second = await b.next();
  assert.deepEqual([first.i, first.id, second.i, second.id], [5, 51, 6, 52]);
  assert.equal((await a.next()).t, 'hi');
  a.send({ t: 'gf', k: 1, i: 7 });
  const third = await b.next();
  assert.deepEqual([third.i, third.id], [7, 53], 'and after it they go out at once');
  await s.stop();
});
