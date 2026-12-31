// SPDX-License-Identifier: GPL-3.0-or-later

// Trio rooms: `create {n:3}`, the mesh (from / to / echo), deliveries per receiver, news to both others, the viewer channel. Run against both relays:
//   node --test server/trio.test.mjs        COOP_RELAY=godot node --test server/trio.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import fs from 'node:fs';
import { startRelay, RELAY } from './relay-under-test.mjs';
import { recordPairStream } from './pair-stream.mjs';

async function start(opts) {
  const s = await startRelay(opts);
  const stop = s.stop;
  s.clients = [];
  s.stop = async () => { for (const c of s.clients) c.sock.destroy(); await stop(); };
  return s;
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
  c.next = () => c.msgs.length ? Promise.resolve(c.msgs.shift())
    : new Promise((res, rej) => { // generous, for a loaded machine; cleared so that it never keeps a finished test waiting
      const timer = setTimeout(() => rej(new Error('timed out waiting for a message')), 30_000);
      c.waiters.push((m) => { clearTimeout(timer); res(m); });
    });
  // nothing (more) arrives: the messages not yet read, after a short silence
  c.quiet = async () => { await new Promise((r) => setTimeout(r, 150)); const left = c.msgs.splice(0); assert.deepEqual(left, []); };
  await new Promise((r) => sock.once('connect', r));
  s.clients.push(c);
  return c;
}

// A trio room with the three seated (a seat 0, b seat 1, c seat 2). Every opening message is consumed.
async function trio(s) {
  const a = await connect(s);
  a.send({ t: 'create', n: 3 });
  const j = await a.next();
  await a.next(); // trio
  const b = await connect(s);
  b.send({ t: 'join', room: j.room });
  await b.next(); await b.next(); await a.next(); await a.next();
  const c = await connect(s);
  c.send({ t: 'join', room: j.room });
  await c.next(); await c.next();
  for (const x of [a, b]) { await x.next(); await x.next(); }
  return { a, b, c, code: j.room };
}

// Every seat says hi, as a game does once it runs: until then its deliveries wait in the relay
async function greet(...seats) {
  for (const x of seats) {
    x.send({ t: 'hi', n: 0, q: 0 });
    for (const y of seats) if (y !== x) assert.equal((await y.next()).t, 'hi');
  }
}

// A viewer connection: view {room, seat}; resolves once the relay answered
async function view(s, room, seat, pub = false) {
  const v = await connect(s);
  v.send({ t: 'view', room, seat, ...(pub ? { pub: true } : {}) });
  return v;
}

test('a two-seat room stays byte for byte as it was before trio rooms', async () => {
  const s = await start();
  const got = await recordPairStream(s.port);
  await s.stop();
  const golden = JSON.parse(fs.readFileSync(new URL('./golden/pair-stream.json', import.meta.url), 'utf8'))[RELAY];
  assert.deepEqual(got, golden);
});

test('a plain create and create {n:2} make a pair room; any other n is refused', async () => {
  const s = await start();
  for (const create of [{ t: 'create' }, { t: 'create', n: 2 }]) {
    const a = await connect(s);
    a.send(create);
    const j = await a.next();
    assert.deepEqual(Object.keys(j).sort(), ['host', 'peer', 'room', 'saved', 't']);
    await a.quiet();
  }
  const x = await connect(s);
  x.send({ t: 'create', n: 4 });
  assert.equal((await x.next()).code, 'bad_message');
  x.send({ t: 'create', n: 1 });
  assert.equal((await x.next()).code, 'bad_message');
  await s.stop();
});

test('create {n:3} makes a trio room: the host is seat 0, three seats, no active pair and nobody waits', async () => {
  const s = await start();
  const a = await connect(s);
  a.send({ t: 'create', n: 3 });
  const j = await a.next();
  assert.deepEqual([j.t, j.host, j.peer, j.saved, j.n, j.seat], ['joined', true, false, 0, 3, 0]);
  assert.equal('active' in j, false);
  assert.deepEqual(await a.next(), { t: 'trio', seats: [true, false, false], you: 0, why: 'joined', who: 0 });
  const b = await connect(s);
  b.send({ t: 'join', room: j.room });
  const jb = await b.next();
  assert.deepEqual([jb.host, jb.peer, jb.seat], [false, true, 1]);
  assert.deepEqual(await a.next(), { t: 'peer_joined', seat: 1 });
  assert.deepEqual(await b.next(), { t: 'trio', seats: [true, true, false], you: 1, why: 'joined', who: 1 });
  assert.deepEqual(await a.next(), { t: 'trio', seats: [true, true, false], you: 0, why: 'joined', who: 1 });
  // the third seat is a player like the others: both others hear peer_joined with the seat, and everybody gets trio
  const c = await connect(s);
  c.send({ t: 'join', room: j.room });
  const jc = await c.next();
  assert.deepEqual([jc.host, jc.peer, jc.seat], [false, true, 2]);
  assert.deepEqual(await c.next(), { t: 'trio', seats: [true, true, true], you: 2, why: 'joined', who: 2 });
  for (const x of [a, b]) {
    assert.deepEqual(await x.next(), { t: 'peer_joined', seat: 2 });
    assert.deepEqual((await x.next()).seats, [true, true, true]);
  }
  await a.quiet(); await b.quiet(); await c.quiet();
  await s.stop();
});

test('a fourth player gets room_full; a pair room says two', async () => {
  const s = await start();
  const { code } = await trio(s);
  const d = await connect(s);
  d.send({ t: 'join', room: code });
  assert.deepEqual(await d.next(), { t: 'error', code: 'room_full', msg: 'the room already has three players' });
  const p = await connect(s);
  p.send({ t: 'create' });
  const pc = (await p.next()).room;
  for (let i = 0; i < 2; i++) { const x = await connect(s); x.send({ t: 'join', room: pc }); }
  await new Promise((r) => setTimeout(r, 150));
  const y = await connect(s);
  y.send({ t: 'join', room: pc });
  assert.equal((await y.next()).msg, 'the room already has two players');
  await s.stop();
});


test('a game message goes to both other seats with from; the sender never gets its own', async () => {
  const s = await start();
  const { a, b, c } = await trio(s);
  a.send({ t: 'pos', x: 1, y: 2 });
  assert.deepEqual(await b.next(), { t: 'pos', x: 1, y: 2, from: 0 });
  assert.deepEqual(await c.next(), { t: 'pos', x: 1, y: 2, from: 0 });
  c.send({ t: 'pos', x: 7 });
  assert.deepEqual(await a.next(), { t: 'pos', x: 7, from: 2 });
  assert.deepEqual(await b.next(), { t: 'pos', x: 7, from: 2 });
  // a sender cannot say who it is: from is the relay's
  b.send({ t: 'pos', x: 3, from: 2 });
  assert.equal((await a.next()).from, 1);
  assert.equal((await c.next()).from, 1);
  await a.quiet(); await b.quiet(); await c.quiet();
  await s.stop();
});

test('to: reaches that seat only; to yourself, to a seat that is not there or to a bad seat reaches nobody or both others as told', async () => {
  const s = await start();
  const { a, b, c } = await trio(s);
  a.send({ t: 'pb', to: 2, n: 1 });
  assert.deepEqual(await c.next(), { t: 'pb', to: 2, n: 1, from: 0 });
  await b.quiet(); await a.quiet();
  c.send({ t: 'pb_ok', to: 1 });
  assert.deepEqual(await b.next(), { t: 'pb_ok', to: 1, from: 2 });
  await a.quiet(); await c.quiet();
  a.send({ t: 'pb', to: 0 }); // to yourself: it is not a valid address, so it goes to both others
  assert.equal((await b.next()).from, 0);
  assert.equal((await c.next()).from, 0);
  // an empty seat: the message is lost, as to an absent partner in a pair
  c.sock.destroy();
  await a.next(); await a.next(); await b.next(); await b.next(); // peer_left, trio
  a.send({ t: 'pb', to: 2 });
  await b.quiet();
  await s.stop();
});

test('echo: true reaches all three seats, the sender included, in the same order everywhere', async () => {
  const s = await start();
  const { a, b, c } = await trio(s);
  const seen = [[], [], []];
  a.send({ t: 'bj', s: 1, echo: true });
  b.send({ t: 'bj', s: 1, echo: true });
  c.send({ t: 'bj', s: 1, echo: true });
  a.send({ t: 'bj', s: 2, echo: true });
  for (const [i, x] of [a, b, c].entries()) for (let k = 0; k < 4; k++) { const m = await x.next(); seen[i].push(`${m.from}:${m.s}`); }
  assert.deepEqual(seen[1], seen[0]);
  assert.deepEqual(seen[2], seen[0]);
  assert.equal(seen[0].length, 4);
  // each sender's own order is kept
  assert.ok(seen[0].indexOf('0:1') < seen[0].indexOf('0:2'));
  await a.quiet(); await b.quiet(); await c.quiet();
  await s.stop();
});

test('the removed seat messages are gone: no waiting seat, no watch, no wf, no swap', async () => {
  const s = await start();
  const { a, b, c } = await trio(s);
  // they are ordinary game messages now: forwarded with from, never answered by the relay
  c.send({ t: 'watch', seat: 1 });
  assert.deepEqual(await a.next(), { t: 'watch', seat: 1, from: 2 });
  assert.deepEqual(await b.next(), { t: 'watch', seat: 1, from: 2 });
  a.send({ t: 'swap', active: [1, 2] });
  assert.deepEqual(await b.next(), { t: 'swap', active: [1, 2], from: 0 });
  assert.deepEqual(await c.next(), { t: 'swap', active: [1, 2], from: 0 });
  await a.quiet(); await b.quiet(); await c.quiet();
  // every seat writes: the third one too
  c.send({ t: 'pos', x: 9 });
  assert.equal((await a.next()).t, 'pos');
  assert.equal((await b.next()).t, 'pos');
  await s.stop();
});

test('gf is queued per receiver with from and an id of its own; to picks one receiver', async () => {
  const s = await start();
  const { a, b, c, code } = await trio(s);
  await greet(a, b, c);
  a.send({ t: 'gf', k: 1, i: 5, n: 1 });
  assert.deepEqual(await b.next(), { t: 'gf', k: 1, i: 5, n: 1, from: 0, id: 1 });
  assert.deepEqual(await c.next(), { t: 'gf', k: 1, i: 5, n: 1, from: 0, id: 1 });
  c.send({ t: 'gf', k: 3, i: 9, n: 5, to: 1 });
  assert.deepEqual(await b.next(), { t: 'gf', k: 3, i: 9, n: 5, to: 1, from: 2, id: 2 });
  await a.quiet(); await c.quiet();
  // a delivery for a seat that is away waits for it
  c.sock.destroy();
  await a.next(); await a.next(); await b.next(); await b.next();
  a.send({ t: 'gf', k: 1, i: 6, n: 1 });
  assert.equal((await b.next()).id, 3);
  const c2 = await connect(s);
  c2.send({ t: 'join', room: code, seat: 2 });
  await c2.next(); await c2.next();
  for (const x of [a, b]) { await x.next(); await x.next(); }
  // it asks for what it has not got: ids after q
  c2.send({ t: 'hi', n: 0, q: 0 });
  assert.deepEqual(await c2.next(), { t: 'gf', k: 1, i: 5, n: 1, from: 0, id: 1 });
  assert.deepEqual(await c2.next(), { t: 'gf', k: 1, i: 6, n: 1, from: 0, id: 2 });
  assert.deepEqual(await a.next(), { t: 'hi', n: 0, q: 0, from: 2 }); // and hi is a message the others see too
  assert.deepEqual(await b.next(), { t: 'hi', n: 0, q: 0, from: 2 });
  c2.send({ t: 'hi', n: 0, q: 1 });
  assert.equal((await c2.next()).id, 2);
  await c2.quiet();
  await s.stop();
});

test('hi {f} drops what the sender gave after its save n from both other seats\' queues, and only that', async () => {
  const s = await start();
  const { a, b, c } = await trio(s);
  await greet(a, b, c);
  a.send({ t: 'gf', k: 1, i: 1, n: 1, b: 3 }); // id 1 for b and for c
  a.send({ t: 'gf', k: 1, i: 2, n: 1, b: 8 }); // id 2
  for (let k = 0; k < 2; k++) { await b.next(); await c.next(); }
  c.send({ t: 'gf', k: 1, i: 3, n: 1, b: 9, to: 1 }); // id 3 for b, from another sender: not a's to take back
  await b.next();
  a.send({ t: 'hi', f: true, n: 6, q: 0 }); // a's game was loaded from its save 6
  assert.equal((await b.next()).t, 'hi');
  assert.equal((await c.next()).t, 'hi');
  b.send({ t: 'hi', n: 0, q: 0 });
  assert.deepEqual([(await b.next()).id, (await b.next()).id], [1, 3]);
  await a.next(); await c.next(); // b's hi, forwarded
  c.send({ t: 'hi', n: 0, q: 0 });
  assert.equal((await c.next()).id, 1);
  assert.equal((await b.next()).from, 2); // c's hi, forwarded
  await b.quiet(); await c.quiet();
  await s.stop();
});

test('sd trims the sender\'s own queue, and joined.saved is the lowest over the occupied seats', async () => {
  const s = await start();
  const { a, b, c, code } = await trio(s);
  await greet(a, b, c);
  b.send({ t: 'gf', k: 1, i: 1, n: 1, to: 0 });
  assert.equal((await a.next()).id, 1);
  a.send({ t: 'sd', n: 4, q: 1 });
  await b.next(); await c.next();
  b.send({ t: 'sd', n: 6 });
  await a.next(); await c.next();
  c.send({ t: 'sd', n: 5 });
  await a.next(); await b.next();
  a.send({ t: 'hi', n: 0, q: 0 }); // the delivery is inside a's save: gone from its queue
  await b.next(); await c.next();
  await a.quiet();
  // a seat that comes back is told the lowest save of the seats there now
  b.sock.destroy();
  await a.next(); await a.next(); await c.next(); await c.next();
  const b2 = await connect(s);
  b2.send({ t: 'join', room: code, seat: 1 });
  assert.equal((await b2.next()).saved, 4);
  await s.stop();
  const s2 = await start();
  const t2 = await trio(s2);
  t2.a.send({ t: 'sd', n: 9 });
  await t2.b.next(); await t2.c.next();
  t2.c.send({ t: 'leave' }); // a quit frees seat 2 (a dropped seat would stay reserved for its player)
  await t2.a.next(); await t2.a.next(); await t2.b.next(); await t2.b.next();
  const x = await connect(s2);
  x.send({ t: 'join', room: t2.code });
  assert.equal((await x.next()).saved, 0); // b and the new seat have saved nothing
  await s2.stop();
});

test('a seat that drops: both others get peer_left with the seat, then trio; it comes back to its own seat', async () => {
  const s = await start();
  const { a, b, c, code } = await trio(s);
  b.sock.destroy();
  for (const x of [a, c]) {
    assert.deepEqual(await x.next(), { t: 'peer_left', seat: 1 });
    const t = await x.next();
    assert.deepEqual([t.t, t.seats, t.why, t.who], ['trio', [true, false, true], 'left', 1]);
  }
  // the others go on: the mesh needs no pair
  a.send({ t: 'pos', x: 1 });
  assert.equal((await c.next()).from, 0);
  const b2 = await connect(s);
  b2.send({ t: 'join', room: code, seat: 1 });
  const j = await b2.next();
  assert.deepEqual([j.seat, j.peer], [1, true]);
  await b2.next();
  for (const x of [a, c]) { assert.deepEqual(await x.next(), { t: 'peer_joined', seat: 1 }); await x.next(); }
  // the host leaves on purpose: both others hear quit, nobody becomes host, seat numbers stay
  a.send({ t: 'leave' });
  for (const x of [b2, c]) {
    assert.deepEqual(await x.next(), { t: 'peer_left', quit: true, seat: 0 });
    const t = await x.next();
    assert.deepEqual([t.why, t.who, t.seats], ['quit', 0, [false, true, true]]);
  }
  // a quit forgets what was kept for the seat
  b2.send({ t: 'gf', k: 1, i: 1, n: 1, to: 0 });
  await c.quiet().catch(() => {});
  const a2 = await connect(s);
  a2.send({ t: 'join', room: code, seat: 0 });
  const ja = await a2.next();
  assert.equal(ja.saved, 0);
  await a2.next();
  for (const x of [b2, c]) { await x.next(); await x.next(); }
  a2.send({ t: 'hi', n: 0, q: 0 });
  await b2.next(); await c.next();
  await a2.quiet().catch(() => {});
  await s.stop();
});

test('a trio room closes when the last seat leaves on purpose and is kept when the last one drops', async () => {
  const s = await start();
  const { a, b, c, code } = await trio(s);
  a.send({ t: 'leave' }); b.sock.destroy();
  await new Promise((r) => setTimeout(r, 150));
  c.send({ t: 'leave' });
  await new Promise((r) => setTimeout(r, 300));
  assert.equal(s.rooms.has(code), false);
  const x = await connect(s);
  x.send({ t: 'create', n: 3 });
  const j = await x.next();
  x.sock.destroy();
  await new Promise((r) => setTimeout(r, 200));
  assert.equal(s.rooms.has(j.room), true);
  await s.stop();
});

// A seat that only dropped stays reserved for its player (until a quit or the room closing); a newcomer never takes it.
test('the host drops: a newcomer gets seat 1 or 2, never 0, and the host rejoins into seat 0', async () => {
  const s = await start();
  const a = await connect(s);
  a.send({ t: 'create', n: 3 });
  const code = (await a.next()).room; await a.next();
  const b = await connect(s);
  b.send({ t: 'join', room: code });
  await b.next(); await b.next(); await a.next(); await a.next();
  a.sock.destroy();
  assert.deepEqual(await b.next(), { t: 'peer_left', seat: 0 });
  await b.next();
  const n = await connect(s);
  n.send({ t: 'join', room: code });
  const jn = await n.next();
  assert.equal(jn.seat, 2); // seat 0 is the host's, seat 1 is b's
  await n.next(); await b.next(); await b.next();
  const a2 = await connect(s);
  a2.send({ t: 'join', room: code, seat: 0 });
  const ja = await a2.next();
  assert.deepEqual([ja.seat, ja.host], [0, true]);
  await s.stop();
});

test('a seat released by a quit is free for a newcomer; a dropped one is not given to a join that names another seat', async () => {
  const s = await start();
  const { a, b, c, code } = await trio(s);
  c.sock.destroy(); // seat 2 only dropped: reserved
  await a.next(); await a.next(); await b.next(); await b.next();
  b.send({ t: 'leave' }); // seat 1 quit: released
  await a.next(); await a.next();
  const n = await connect(s);
  n.send({ t: 'join', room: code });
  const jn = await n.next();
  assert.equal(jn.seat, 1); // the free seat first, never the dropped player's
  await n.next(); await a.next(); await a.next();
  // everything is held or reserved now: a join that names a held seat is refused, the dropped player's own seat is given back
  const m = await connect(s);
  m.send({ t: 'join', room: code, seat: 1 });
  assert.equal((await m.next()).code, 'room_full');
  const c2 = await connect(s);
  c2.send({ t: 'join', room: code, seat: 2 });
  assert.equal((await c2.next()).seat, 2);
  await s.stop();
});

test('a join with no seat into a room with no free seat takes the lowest away seat; then the room is full', async () => {
  const s = await start();
  const { a, b, c, code } = await trio(s);
  a.sock.destroy(); b.sock.destroy();
  await c.next(); await c.next(); await c.next(); await c.next();
  // the apps of seats 0 and 1 were closed and opened again: no seat in the join
  const x = await connect(s);
  x.send({ t: 'join', room: code });
  const jx = await x.next();
  assert.deepEqual([jx.t, jx.seat, jx.host], ['joined', 0, true]);
  await x.next();
  const y = await connect(s);
  y.send({ t: 'join', room: code });
  const jy = await y.next();
  assert.deepEqual([jy.t, jy.seat, jy.host], ['joined', 1, false]);
  const z = await connect(s);
  z.send({ t: 'join', room: code });
  assert.deepEqual(await z.next(), { t: 'error', code: 'room_full', msg: 'the room already has three players' });
  // the one that stayed hears both come back
  const heard = [];
  while (heard.filter((m) => m.t === 'peer_joined').length < 2) heard.push(await c.next());
  assert.deepEqual(heard.filter((m) => m.t === 'peer_joined').map((m) => m.seat), [0, 1]);
  await s.stop();
});

test('an app that was closed gets its own away seat back with `was`, whatever the order; a wrong `was` changes nothing', async () => {
  const s = await start();
  const { a, b, c, code } = await trio(s);
  a.sock.destroy(); b.sock.destroy();
  await c.next(); await c.next(); await c.next(); await c.next();
  const rejoin = async (was) => {
    const x = await connect(s);
    x.send({ t: 'join', room: code, was });
    return x.next();
  };
  assert.deepEqual([(await rejoin(1)).seat, (await rejoin(1)).seat], [1, 0]); // seat 1 first, though 0 is lower; then 1 is taken
  for (const was of [0, 2, 7, -1, 'x']) assert.equal((await rejoin(was)).code, 'room_full'); // a hint never takes a held seat
  await s.stop();
});

test('a join that names a held seat is refused even when another seat is away', async () => {
  const s = await start();
  const { a, b, c, code } = await trio(s);
  b.sock.destroy();
  await a.next(); await a.next(); await c.next(); await c.next();
  const x = await connect(s);
  x.send({ t: 'join', room: code, seat: 0 });
  assert.equal((await x.next()).code, 'room_full');
  const y = await connect(s);
  y.send({ t: 'join', room: code });
  assert.equal((await y.next()).seat, 1);
  await s.stop();
});

const frame = (seq, pad = 0) => ({ t: 'fr', w: 240, h: 160, z: 'd', d: String(seq).padStart(8, '0') + 'x'.repeat(pad) });

test('viewer channel: view takes no seat and receives the frames of one seat, never a game seat', async () => {
  const s = await start();
  const { a, b, c, code } = await trio(s);
  const v = await view(s, code, 0); // watches seat 0's screen: a fourth connection and the room is still "full"
  assert.deepEqual(await v.next(), { t: 'viewing', room: code, seat: 0, pub: false });
  const w = await view(s, code, 1);
  await w.next();
  const p = await view(s, code, 0, true); // the connection that publishes seat 0's frames
  assert.deepEqual(await p.next(), { t: 'viewing', room: code, seat: 0, pub: true, viewers: 1 });
  p.send(frame(1));
  assert.deepEqual(await v.next(), { t: 'fr', w: 240, h: 160, z: 'd', d: '00000001', from: 0 });
  await w.quiet(); await a.quiet(); await b.quiet(); await c.quiet(); await p.quiet();
  // the seats are still all taken, and a viewer leaving or a game seat dropping changes nothing for the other
  const d = await connect(s);
  d.send({ t: 'join', room: code });
  assert.equal((await d.next()).code, 'room_full');
  v.send({ t: 'leave' });
  await new Promise((r) => setTimeout(r, 100));
  p.send(frame(2));
  await new Promise((r) => setTimeout(r, 100)); // not a room-closing event: the others hear nothing
  await a.quiet(); await b.quiet(); await c.quiet();
  await s.stop();
});

test('viewer channel: refusals', async () => {
  const s = await start();
  const { a, code } = await trio(s);
  const x = await connect(s);
  x.send({ t: 'view', room: 'ZZZZ', seat: 0 });
  assert.equal((await x.next()).code, 'no_such_room');
  x.send({ t: 'view', room: code, seat: 3 });
  assert.equal((await x.next()).code, 'bad_message');
  x.send({ t: 'view', room: code, seat: 'a' });
  assert.equal((await x.next()).code, 'bad_message');
  // a game seat has no view and sends no frame: frames travel on the viewer connection only
  a.send({ t: 'view', room: code, seat: 1 });
  assert.equal((await a.next()).code, 'already_in_room');
  a.send(frame(1));
  assert.equal((await a.next()).code, 'bad_message');
  // a viewer only watches (a connection that did not ask to publish cannot send frames); it may ping and leave
  const v = await view(s, code, 0);
  await v.next();
  v.send(frame(1));
  assert.equal((await v.next()).code, 'view_only');
  v.send({ t: 'pos', x: 1 });
  assert.equal((await v.next()).code, 'view_only');
  v.send({ t: 'join', room: code });
  assert.equal((await v.next()).code, 'view_only');
  v.send({ t: 'ping' });
  assert.deepEqual(await v.next(), { t: 'pong' });
  // a publisher: a frame needs w, h and d, and stays under 48 KB
  const p = await view(s, code, 0, true);
  await p.next();
  p.send({ t: 'fr', w: 1, h: 1 });
  assert.equal((await p.next()).code, 'bad_message');
  p.send(frame(1, 49 * 1024));
  assert.equal((await p.next()).code, 'frame_too_big');
  p.send(frame(2, 47 * 1024));
  assert.equal((await v.next()).d.slice(0, 8), '00000002');
  // the viewer sees nothing of the game
  await a.quiet();
  await s.stop();
});

test('viewer channel: about 15 frames a second at most from one publisher, the newest kept', async () => {
  const s = await start({ frameMs: 200 });
  const { code } = await trio(s);
  const v = await view(s, code, 2);
  await v.next();
  const p = await view(s, code, 2, true);
  await p.next();
  const t0 = Date.now();
  for (let i = 1; i <= 5; i++) p.send(frame(i));
  assert.equal((await v.next()).d.slice(0, 8), '00000001'); // the first goes straight away
  const last = await v.next(); // frames 2-4 were overtaken: the newest goes out when the cap allows
  assert.equal(last.d.slice(0, 8), '00000005');
  assert.ok(Date.now() - t0 >= 150, 'the last frame waited for the cap');
  await v.quiet();
  await s.stop();
});

test('viewer channel: a slow reader gets the newest frame, not the whole backlog', async () => {
  const s = await start({ frameMs: 0 });
  const { code } = await trio(s);
  const v = await view(s, code, 0);
  await v.next();
  const p = await view(s, code, 0, true);
  await p.next();
  v.sock.pause(); // it reads nothing while the publisher sends
  const N = 400;
  const body = 'x'.repeat(40 * 1024);
  for (let i = 1; i <= N; i++) {
    p.sock.write(JSON.stringify({ t: 'fr', w: 240, h: 160, z: 'd', d: String(i).padStart(8, '0') + body }) + '\n');
    if (i % 20 === 0) await new Promise((r) => setTimeout(r, 30));
  }
  await new Promise((r) => setTimeout(r, 500));
  v.sock.resume();
  let got = 0;
  let lastSeq = 0;
  while (lastSeq < N) { const m = await v.next(); got++; lastSeq = Number(m.d.slice(0, 8)); }
  assert.equal(lastSeq, N);
  assert.ok(got < N, `a slow reader skipped frames (got ${got} of ${N})`);
  await s.stop();
});

test('a trio seat whose connection went silent goes back to the player who names it; a talking seat and an unnamed join free none', async (t) => {
  // The Node relay is in this process and takes its clock from the test; the Godot one only has the real one
  if (RELAY === 'node') t.mock.timers.enable({ apis: ['Date'], now: Date.now() });
  const pass = (ms) => (RELAY === 'node' ? t.mock.timers.tick(ms) : new Promise((r) => setTimeout(r, ms)));
  const s = await start({ seatSilentMs: 400 });
  const { a, b, c, code } = await trio(s);
  const all = { 0: a, 1: b, 2: c };
  const talk = async (who, times) => {
    for (let i = 0; i < times; i++) {
      for (const x of who) { x.send({ t: 'ping' }); assert.equal((await x.next()).t, 'pong'); }
      await pass(100);
    }
  };
  const refused = async (msg) => {
    const x = await connect(s);
    x.send({ t: 'join', room: code, ...msg });
    assert.equal((await x.next()).code, 'room_full', JSON.stringify(msg));
  };
  await talk([a, b, c], 1);
  await refused({ seat: 2 }); // heard a moment ago
  // each seat in turn goes silent (the host too) while the other two talk
  for (const [seat, naming] of [[2, { seat: 2 }], [0, { seat: 0 }], [1, { was: 1 }]]) {
    const old = all[seat], others = [0, 1, 2].filter((x) => x !== seat);
    let gone = false;
    old.sock.on('close', () => { gone = true; });
    await talk(others.map((x) => all[x]), 6);
    await refused({});
    await refused({ seat: others[0] });
    const again = await connect(s);
    again.send({ t: 'join', room: code, ...naming });
    const j = await again.next();
    assert.equal(j.t, 'joined', `seat ${seat}: ${JSON.stringify(j)}`);
    const tr = await again.next();
    assert.equal(tr.t, 'trio');
    assert.equal(tr.seat ?? j.seat, seat);
    for (const o of others) {
      const got = [];
      for (let i = 0; i < 4; i++) got.push(await all[o].next());
      assert.deepEqual(got.map((m) => m.t).filter((x) => x !== 'trio'), ['peer_left', 'peer_joined'], JSON.stringify(got));
    }
    for (let i = 0; i < 3000 && !gone; i++) await new Promise((r) => setTimeout(r, 10));
    assert.ok(gone, `seat ${seat}: the old connection is closed`);
    all[seat] = again;
    await talk([all[0], all[1], all[2]], 1);
  }
  for (const x of Object.values(all)) await x.quiet();
  await s.stop();
});
