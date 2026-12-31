// SPDX-License-Identifier: GPL-3.0-or-later

// The viewer channel's secret, on both relays (COOP_RELAY=godot): a wrong one is refused, a missing one is accepted by default.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { startRelay } from './relay-under-test.mjs';

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

test('viewer secret: given to a client that names its version, checked when a view carries one', async () => {
  const relay = await startRelay();
  const socks = [];
  const dial = () => {
    const sock = net.connect(relay.port, '127.0.0.1');
    socks.push(sock);
    const got = [];
    let rest = '';
    sock.setEncoding('utf8');
    sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
    sock.on('error', () => {});
    const next = async () => { for (let i = 0; i < 300 && !got.length; i++) await wait(10); return got.shift(); };
    return { next, ask: (m) => { sock.write(`${JSON.stringify(m)}\n`); return next(); } };
  };
  try {
    const host = dial();
    const h = await host.ask({ t: 'create', n: 3, v: 4 });
    const mate = dial();
    const m = await mate.ask({ t: 'join', room: h.room, v: 4 });
    assert.match(h.vk, /^[0-9a-f]{24}$/);
    assert.match(m.vk, /^[0-9a-f]{24}$/);
    const view = (more) => dial().ask({ t: 'view', room: h.room, seat: 0, ...more });
    assert.equal((await view({ k: 'ffffffffffffffffffffffff' })).code, 'view_denied');
    assert.equal((await view({ pub: true, k: m.vk })).code, 'view_denied');
    assert.equal((await view({ pub: true, k: h.vk })).t, 'viewing');
    assert.equal((await view({ k: m.vk })).t, 'viewing');
    assert.equal((await view({})).t, 'viewing', 'an app that sends no secret (an older one) still views here');
    const old = await dial().ask({ t: 'join', room: h.room });
    assert.equal(old.t, 'joined');
    assert.equal(old.vk, undefined);
    assert.deepEqual(relay.errors?.() ?? [], []);
  } finally {
    socks.forEach((s) => s.destroy());
    await relay.stop();
  }
});

test('a rejoin with the seat secret takes back that very seat; a wrong one looks like an unknown room', async () => {
  const relay = await startRelay();
  const socks = [];
  const dial = () => {
    const sock = net.connect(relay.port, '127.0.0.1');
    socks.push(sock);
    const got = [];
    let rest = '';
    sock.setEncoding('utf8');
    sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
    sock.on('error', () => {});
    const next = async () => { for (let i = 0; i < 300 && !got.length; i++) await wait(10); return got.shift(); };
    return { sock, next, ask: (m) => { sock.write(`${JSON.stringify(m)}\n`); return next(); } };
  };
  try {
    const host = dial();
    const h = await host.ask({ t: 'create', v: 4 });
    const g = await dial().ask({ t: 'join', room: h.room, v: 4 });
    const unknown = await dial().ask({ t: 'join', room: 'ZZZZZZZZ', v: 4, k: g.vk });
    const wrong = await dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: 'f'.repeat(24) });
    assert.deepEqual(wrong, unknown);
    assert.equal(wrong.code, 'no_such_room');
    const back = await dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: g.vk });
    assert.deepEqual([back.t, back.host, back.vk], ['joined', false, g.vk]);
  } finally {
    socks.forEach((s) => s.destroy());
    await relay.stop();
  }
});

// The partner's screen in a room of two (`private: true`): only the two who sit in it, each with their own secret, whatever the relay's
// setting for a missing one.
async function pairRoom(run, make = { t: 'create', v: 4 }) {
  const relay = await startRelay();
  const socks = [];
  const dial = () => {
    const sock = net.connect(relay.port, '127.0.0.1');
    socks.push(sock);
    const got = [];
    let rest = '';
    sock.setEncoding('utf8');
    sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
    sock.on('error', () => {});
    const next = async () => { for (let i = 0; i < 300 && !got.length; i++) await wait(10); return got.shift(); };
    const say = (m) => sock.write(`${JSON.stringify(m)}\n`);
    return { sock, got, next, say, ask: (m) => { say(m); return next(); }, frames: () => got.splice(0).filter((m) => m.t === 'fr').map((m) => m.d) };
  };
  try {
    const host = dial();
    const h = await host.ask(make);
    const mate = dial();
    const m = await mate.ask({ t: 'join', room: h.room, v: 4 });
    const open = async (more) => { const c = dial(); c.first = await c.ask({ t: 'view', room: h.room, seat: 0, private: true, ...more }); return c; };
    const show = async (from, d) => { from.say({ t: 'fr', w: 240, h: 160, z: 'p5d', d }); await wait(200); };
    await run({ h, m, host, mate, dial, open, show });
    assert.deepEqual(relay.errors?.() ?? [], []);
  } finally {
    socks.forEach((s) => s.destroy());
    await relay.stop();
  }
}

test('a private picture: a secret is asked for on both sides, and nobody else gets or puts in a frame', () => pairRoom(async ({ h, m, host, mate, open, show }) => {
  const code = async (more) => (await open(more)).first.code;
  assert.equal(await code({}), 'view_denied', 'watching with the room code alone');
  assert.equal(await code({ pub: true }), 'view_denied', 'publishing with the room code alone');
  assert.equal(await code({ k: '' }), 'view_denied');
  assert.equal(await code({ k: 'f'.repeat(24) }), 'view_denied');
  assert.equal(await code({ pub: true, k: m.vk }), 'view_denied', 'the other seat\'s secret does not publish');
  assert.equal(await code({ k: h.vk }), 'view_denied', 'a player does not watch their own');
  const pub = await open({ pub: true, k: h.vk });
  assert.deepEqual(pub.first, { t: 'viewing', room: h.room, seat: 0, pub: true, private: true }, 'the relay says that it holds to it');
  const mine = await open({ k: m.vk });
  assert.deepEqual(mine.first, { t: 'viewing', room: h.room, seat: 0, pub: false, private: true });
  assert.deepEqual(pub.got, [], 'a private publisher is told no count of viewers');
  const old = await open({ private: undefined }); // the older contract, still open to a trio's battle picture
  const oldKeyed = await open({ private: undefined, k: m.vk });
  const inject = await open({ private: undefined, pub: true });
  assert.deepEqual([old, oldKeyed, inject].map((c) => c.first.t), ['viewing', 'viewing', 'viewing']);
  assert.equal(old.first.private, undefined);
  await show(pub, 'AAAA');
  assert.deepEqual([mine, old, oldKeyed].map((c) => c.frames()), [['AAAA'], [], []]);
  await show(inject, 'ZZZZ');
  assert.deepEqual([mine, old, oldKeyed].map((c) => c.frames()), [[], ['ZZZZ'], ['ZZZZ']], 'an open publisher never reaches the private viewer');
  assert.deepEqual([host.frames(), mate.frames()], [[], []]);
}));

test('a private picture goes to who sits in the other seat now, not to who sat there before', () => pairRoom(async ({ h, m, mate, dial, open, show }) => {
  const pub = await open({ pub: true, k: h.vk });
  const before = await open({ k: m.vk });
  const beforePub = await open({ seat: 1, pub: true, k: m.vk });
  const hostView = await open({ seat: 1, k: h.vk });
  await show(pub, 'AAAA');
  assert.deepEqual(before.frames(), ['AAAA']);
  mate.sock.destroy(); // dropped, not left: the seat is kept for them
  await wait(150);
  await show(pub, 'BBBB');
  assert.deepEqual(before.frames(), [], 'nobody sits there');
  const c = await dial().ask({ t: 'join', room: h.room, v: 4 });
  assert.equal(c.t, 'joined');
  assert.notEqual(c.vk, m.vk);
  const now = await open({ k: c.vk });
  assert.equal((await open({ k: m.vk })).first.code, 'view_denied', 'a new viewer with the old secret');
  assert.equal((await open({ seat: 1, pub: true, k: m.vk })).first.code, 'view_denied', 'a new publisher with the old secret');
  await show(pub, 'CCCC');
  assert.deepEqual([now.frames(), before.frames()], [[], []], 'the picture that was opened for who sat there is not theirs');
  await show(await open({ pub: true, k: h.vk }), 'CCCC'); // the sender opens again, knowing who is there
  assert.deepEqual([now.frames(), before.frames()], [['CCCC'], []]);
  await show(beforePub, 'DDDD');
  assert.deepEqual(hostView.frames(), [], 'nor does the one before show the host anything');
  // the one before comes back with their secret: theirs again
  assert.equal((await dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: m.vk })).t, 'joined');
  await show(pub, 'EEEE');
  assert.deepEqual([now.frames(), before.frames()], [[], ['EEEE']]);
}));

test('a private picture is for whom the sender opened it: a newcomer in the seat gets none, the partner back gets it again', () => pairRoom(async ({ h, m, host, mate, dial, open, show }) => {
  const { pid } = await host.next(); // peer_joined: who the sender shows its screen to
  const pub = await open({ pub: true, k: h.vk }); // names nobody: whoever sat there as it opened
  const mine = await open({ k: m.vk });
  await show(pub, 'AAAA');
  assert.deepEqual(mine.frames(), ['AAAA']);
  mate.sock.destroy();
  await wait(150);
  const c = await dial().ask({ t: 'join', room: h.room, v: 4 });
  const theirs = await open({ k: c.vk });
  assert.equal(theirs.first.t, 'viewing');
  await show(pub, 'BBBB');
  assert.deepEqual(theirs.frames(), [], 'opened before they came');
  const late = await open({ pub: true, k: h.vk, to: pid }); // a sender that has not heard of the newcomer yet
  await show(late, 'CCCC');
  assert.deepEqual(theirs.frames(), [], 'opened for the one before, after the newcomer sat down');
  const back = await dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: m.vk });
  assert.equal(back.t, 'joined');
  await show(pub, 'DDDD');
  await show(late, 'EEEE');
  assert.deepEqual([mine.frames(), theirs.frames()], [['DDDD', 'EEEE'], []], 'the same secret, after a reconnection');
}));

test('a sender that opens while the partner is away reaches them when they are back, and nobody else', () => pairRoom(async ({ h, m, host, mate, dial, open, show }) => {
  const { pid } = await host.next();
  mate.sock.destroy();
  await wait(150);
  const pub = await open({ pub: true, k: h.vk, to: pid });
  assert.equal((await dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: m.vk })).t, 'joined');
  const mine = await open({ k: m.vk });
  await show(pub, 'AAAA');
  assert.deepEqual(mine.frames(), ['AAAA']);
}));

test('when the sender goes, the relay drops what it still holds of their picture', () => pairRoom(async ({ h, m, open }) => {
  const pub = await open({ pub: true, k: h.vk });
  const slow = await open({ k: m.vk }); // confirms nothing: what was sent to it may still be on the way
  const fine = await open({ k: m.vk });
  let gone = 0;
  slow.sock.on('close', () => { gone++; });
  fine.sock.on('close', () => { gone += 10; });
  pub.say({ t: 'fr', w: 240, h: 160, z: 'p5d', d: 'AAAA', i: 1 });
  assert.equal((await fine.next()).i, 1);
  fine.say({ t: 'got', i: 1 });
  await wait(200);
  pub.say({ t: 'leave' });
  await wait(300);
  assert.equal(gone, 1, 'the one that owes a confirmation is cut off, with what waits for it; the other stays');
}));

test('a room of three has no private picture, and its battle picture is as it was', () => pairRoom(async ({ h, m, open, show }) => {
  assert.equal((await open({ k: m.vk })).first.code, 'view_denied');
  assert.equal((await open({ pub: true, k: h.vk })).first.code, 'view_denied');
  const pub = await open({ private: undefined, pub: true, k: h.vk });
  const views = [await open({ private: undefined, k: m.vk }), await open({ private: undefined })];
  await show(pub, 'AAAA');
  assert.deepEqual(views.map((c) => c.frames()), [['AAAA'], ['AAAA']]);
}, { t: 'create', n: 3, v: 4 }));

test('a picture is confirmed: its number goes to the watcher, their `got` to the publisher, once', () => pairRoom(async ({ h, m, open, show }) => {
  const pub = await open({ pub: true, k: h.vk });
  const send = (d, i) => pub.say({ t: 'fr', w: 240, h: 160, z: 'p5d', d, i });
  send('AAAA', 1);
  assert.deepEqual(await pub.next(), { t: 'got', i: 1 }, 'nobody watches: the relay answers, so that the publisher does not wait');
  const mine = await open({ k: m.vk });
  send('BBBB', 2);
  assert.deepEqual(await mine.next(), { t: 'fr', w: 240, h: 160, z: 'p5d', d: 'BBBB', from: 0, i: 2 });
  await wait(150);
  assert.deepEqual(pub.got, [], 'the watcher has said nothing yet');
  for (const i of [1, 3, '2', null]) mine.say({ t: 'got', i });
  mine.say({ t: 'got', i: 2 });
  mine.say({ t: 'got', i: 2 });
  await wait(150);
  assert.deepEqual(pub.got.splice(0), [{ t: 'got', i: 2 }]);
  send('DDDD', 3);
  await wait(150);
  send('EEEE', 4);
  await wait(150);
  for (const i of [3, 3, 4, 3, 4]) mine.say({ t: 'got', i });
  await wait(150);
  assert.deepEqual([mine.got.splice(0).map((f) => f.i), pub.got.splice(0).map((m) => m.i)], [[3, 4], [3, 4]], 'a slow line: each one it was sent, once');
  send('FFFF', 1);
  await wait(150);
  mine.say({ t: 'got', i: 1 });
  await wait(150);
  assert.deepEqual([mine.got.splice(0).length, pub.got.splice(0)], [1, [{ t: 'got', i: 1 }]], 'a publisher that counts from the start again');
  await show(pub, 'CCCC');
  assert.deepEqual([mine.got.splice(0)[0].i, pub.got.length], [undefined, 0], 'an app that numbers nothing is told nothing');
}));

test('a `got` counts only from who sits in the other seat now, and only for a private picture', () => pairRoom(async ({ h, m, mate, dial, open }) => {
  const pub = await open({ pub: true, k: h.vk });
  const mine = await open({ k: m.vk });
  pub.say({ t: 'fr', w: 240, h: 160, z: 'p5d', d: 'AAAA', i: 7 });
  assert.equal((await mine.next()).i, 7);
  mate.sock.destroy();
  await wait(150);
  assert.equal((await dial().ask({ t: 'join', room: h.room, v: 4 })).t, 'joined');
  mine.say({ t: 'got', i: 7 });
  const plain = await open({ private: undefined });
  assert.equal((plain.say({ t: 'got', i: 7 }), await plain.next()).code, 'view_only');
  await wait(150);
  assert.deepEqual(pub.got, []);
}));

test('plain viewers do not take the place of the partner\'s screen', () => pairRoom(async ({ h, m, open }) => {
  const last = [];
  for (let i = 0; i < 30; i++) last.push((await open({ private: undefined })).first);
  assert.equal(last.at(-1).code, 'room_full');
  assert.equal((await open({ pub: true, k: h.vk })).first.t, 'viewing');
  assert.equal((await open({ k: m.vk })).first.t, 'viewing');
}));

test('a room takes few private viewers, and as few senders', () => pairRoom(async ({ h, m, open }) => {
  for (const [more, k] of [[{}, m.vk], [{ pub: true }, h.vk]]) {
    const all = [];
    for (let i = 0; i < 5; i++) all.push((await open({ ...more, k })).first);
    assert.deepEqual(all.map((a) => a.code ?? a.t), ['viewing', 'viewing', 'viewing', 'viewing', 'room_full']);
  }
  assert.equal((await open({ private: undefined })).first.t, 'viewing', 'plain ones are counted apart');
}));

test('a picture of an absurd size or format goes to nobody, and only what a picture has goes on', () => pairRoom(async ({ h, m, open }) => {
  for (const own of [true, undefined]) {
    const pub = await open({ private: own, pub: true, k: h.vk });
    const view = await open({ private: own, k: m.vk });
    if (!own) assert.deepEqual(await pub.next(), { t: 'viewers', n: 1 });
    const good = { t: 'fr', w: 240, h: 160, z: 'p5d', d: 'AAAA' };
    for (const bad of [{ w: 1e9 }, { w: -1 }, { h: 0 }, { h: 513 }, { w: 1.5 }, { w: '240' }, { z: { a: 1 } }, { z: 'x'.repeat(17) }, { z: undefined }, { d: 5 }, { i: 'x' }, { i: -1 }, { i: 2 ** 40 }]) {
      pub.say({ ...good, ...bad });
      assert.equal((await pub.next())?.code, 'bad_message', JSON.stringify(bad));
    }
    pub.say({ ...good, from: 1, extra: 'x', room: h.room });
    assert.deepEqual(await view.next(), { ...good, from: 0 });
    assert.deepEqual(view.got, []);
  }
}));

test('the relay names who holds the other seat: the same after a reconnection with their secret, another for anybody else', () => pairRoom(async ({ h, m, host, mate, dial }) => {
  const first = await host.next();
  assert.match(first.pid, /^[0-9a-f]{16}$/);
  assert.match(m.pid, /^[0-9a-f]{16}$/);
  assert.notEqual(first.pid, m.pid);
  assert.ok(![h.vk, m.vk].some((k) => k.includes(m.pid) || k.includes(first.pid)), 'it gives no secret away');
  mate.sock.destroy();
  assert.equal((await host.next()).t, 'peer_left');
  const back = dial();
  assert.equal((await back.ask({ t: 'join', room: h.room, seat: 1, v: 4, k: m.vk })).pid, m.pid);
  assert.deepEqual(await host.next(), { t: 'peer_joined', pid: first.pid });
  back.sock.destroy();
  assert.equal((await host.next()).t, 'peer_left');
  const other = dial();
  assert.equal((await other.ask({ t: 'join', room: h.room, v: 4 })).pid, m.pid, 'the host is who it was');
  const theirs = (await host.next()).pid;
  assert.match(theirs, /^[0-9a-f]{16}$/);
  assert.notEqual(theirs, first.pid);
  other.sock.destroy();
  assert.equal((await host.next()).t, 'peer_left');
  const old = dial(); // no secret, no name
  assert.equal((await old.ask({ t: 'join', room: h.room })).pid, undefined);
  assert.deepEqual(await host.next(), { t: 'peer_joined' });
}));
