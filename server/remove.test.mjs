// SPDX-License-Identifier: GPL-3.0-or-later

// The host takes a person out of a game (`remove`, docs/protocol.md "Removing a player"). Both relays.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { RELAY, startRelay } from './relay-under-test.mjs';

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

function client(socks, port) {
  const sock = net.connect(port, '127.0.0.1');
  socks.push(sock);
  const got = [];
  let rest = '';
  let gone = false;
  sock.setEncoding('utf8');
  sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
  sock.on('error', () => {});
  sock.on('close', () => { gone = true; });
  const say = (m) => sock.write(`${JSON.stringify(m)}\n`);
  const next = async (type) => {
    for (let i = 0; i < 300; i++) {
      while (got.length) { const m = got.shift(); if (!type || m.t === type) return m; }
      await wait(10);
    }
    return undefined;
  };
  const closed = async () => { for (let i = 0; i < 400 && !gone; i++) await wait(10); return gone; };
  return { sock, say, next, got, closed, ask: (m, type) => { say(m); return next(type); } };
}

async function relay(t, opts) {
  const r = await startRelay(opts);
  const socks = [];
  t.after(() => { for (const x of socks) x.destroy(); return r.stop(); });
  return { ...r, dial: () => client(socks, r.port) };
}

async function room(r, n) {
  const a = r.dial();
  const h = await a.ask({ t: 'create', v: 4, ...(n ? { n } : {}) }, 'joined');
  const b = r.dial();
  const g = await b.ask({ t: 'join', room: h.room, v: 4 }, 'joined');
  await a.next('peer_joined');
  let c; let third;
  if (n === 3) {
    c = r.dial();
    third = await c.ask({ t: 'join', room: h.room, v: 4 }, 'joined');
    await a.next('peer_joined');
    await b.next('peer_joined');
  }
  // a delivery reaches a game once it has said `hi`
  for (const x of [a, b, c]) x?.say({ t: 'hi', q: 0 });
  await wait(100);
  for (const x of [a, b, c]) x?.got.splice(0);
  return { a, b, c, h, g, third, code: h.room };
}

test('remove: the guest is closed, its old code, seat and secret are refused, the new code lets someone in', async (t) => {
  const r = await relay(t);
  const p = await room(r);
  p.a.say({ t: 'remove', seat: 1 });
  assert.equal((await p.b.next('error')).code, 'removed');
  assert.deepEqual(await p.a.next('peer_left'), { t: 'peer_left', quit: true });
  const done = await p.a.next('removed');
  assert.equal(done.seat, 1);
  assert.notEqual(done.invite, p.code);
  assert.equal(await p.b.closed(), true);
  for (const m of [
    { t: 'join', room: p.code, v: 4 },
    { t: 'join', room: p.code, v: 4, seat: 1, was: 1 },
    { t: 'join', room: p.code, v: 4, seat: 1, k: p.g.vk },
    { t: 'view', room: p.code, seat: 0 },
    { t: 'view', room: p.code, seat: 0, k: p.g.vk },
    { t: 'view', room: done.invite, seat: 0, k: p.g.vk },
  ]) {
    const x = await r.dial().ask(m);
    assert.equal(x.t, 'error', JSON.stringify(m));
    assert.ok(['no_such_room', 'view_denied'].includes(x.code), `${JSON.stringify(m)} -> ${x.code}`);
  }
  const fresh = await r.dial().ask({ t: 'join', room: done.invite, v: 4 }, 'joined');
  assert.deepEqual([fresh.room, fresh.host], [p.code, false]);
  assert.notEqual(fresh.vk, p.g.vk);
});

test('remove: the host comes back with its own code and secret, and its viewer still works', async (t) => {
  const r = await relay(t);
  const p = await room(r);
  p.a.say({ t: 'remove', seat: 1 });
  await p.a.next('removed');
  assert.equal((await r.dial().ask({ t: 'view', room: p.code, seat: 0, k: p.h.vk })).t, 'viewing');
  p.a.sock.destroy();
  await wait(100);
  const back = await r.dial().ask({ t: 'join', room: p.code, seat: 0, v: 4, k: p.h.vk }, 'joined');
  assert.deepEqual([back.room, back.host], [p.code, true]);
});

test('remove: only the host, by its connection or its secret', async (t) => {
  const r = await relay(t);
  const p = await room(r, 3);
  assert.equal((await p.b.ask({ t: 'remove', seat: 2 }, 'error')).code, 'not_host');
  assert.equal((await r.dial().ask({ t: 'remove', room: p.code, k: p.g.vk, seat: 2 })).code, 'not_host');
  assert.equal((await r.dial().ask({ t: 'remove', room: p.code, k: 'ff'.repeat(12), seat: 2 })).code, 'no_such_room');
  assert.equal((await p.a.ask({ t: 'remove', seat: 0 }, 'error')).code, 'bad_message');
  assert.equal((await p.a.ask({ t: 'remove', seat: 7 }, 'error')).code, 'bad_message');
  p.c.say({ t: 'still', n: 1 });
  assert.equal((await p.a.next('still')).from, 2); // nothing happened
  const done = await r.dial().ask({ t: 'remove', room: p.code, k: p.h.vk, seat: 1 }); // from a connection of its own
  assert.equal(done.t, 'removed');
});

test('remove in a room of three: the third stays as it was, with what waits for it', async (t) => {
  const r = await relay(t);
  const p = await room(r, 3);
  p.a.say({ t: 'gf', k: 1, i: 5, to: 2 });
  p.b.say({ t: 'gf', k: 1, i: 6, to: 2 });
  assert.ok(await p.c.next('gf'));
  assert.ok(await p.c.next('gf'));
  p.c.sock.destroy();
  await wait(100);
  p.a.say({ t: 'gf', k: 1, i: 7, to: 2 });
  p.a.say({ t: 'remove', seat: 1 });
  await p.a.next('removed');
  const c = r.dial();
  const back = await c.ask({ t: 'join', room: p.code, seat: 2, v: 4, k: p.third.vk }, 'joined');
  assert.deepEqual([back.room, back.seat], [p.code, 2]);
  c.say({ t: 'hi', q: 0 });
  const items = [];
  for (let i = 0; i < 3; i++) items.push((await c.next('gf'))?.i);
  assert.deepEqual(items, [5, 6, 7]);
});

test('remove during a delivery: what the removed one had sent the host stays, nothing is queued for it', async (t) => {
  const r = await relay(t);
  const p = await room(r);
  p.b.say({ t: 'gf', k: 1, i: 9 });
  assert.equal((await p.a.next('gf')).i, 9); // not confirmed by a save yet
  p.a.say({ t: 'gf', k: 1, i: 3 });
  p.a.say({ t: 'remove', seat: 1 });
  p.b.say({ t: 'gf', k: 1, i: 10 });
  const done = await p.a.next('removed');
  p.a.say({ t: 'hi', q: 0 });
  assert.equal((await p.a.next('gf')).i, 9);
  const n = r.dial();
  await n.ask({ t: 'join', room: done.invite, v: 4 }, 'joined');
  n.say({ t: 'hi', q: 0 });
  await p.a.next('hi');
  p.a.say({ t: 'after' });
  assert.equal((await n.next()).t, 'after'); // no delivery of the old pair comes first
});

test('remove twice: each removal makes the one before it useless', async (t) => {
  const r = await relay(t);
  const p = await room(r);
  const one = await p.a.ask({ t: 'remove', seat: 1 }, 'removed');
  const two = await p.a.ask({ t: 'remove', seat: 1 }, 'removed');
  assert.equal((await r.dial().ask({ t: 'join', room: one.invite, v: 4 })).code, 'no_such_room');
  assert.equal((await r.dial().ask({ t: 'join', room: two.invite, v: 4 })).t, 'joined');
});

test('remove in a Local game: the old join secret is useless, the new one works', { skip: RELAY !== 'godot' && 'the portal relay only' }, async (t) => {
  const r = await relay(t, { singleRoom: true, remote: true });
  const a = r.dial();
  const h = await a.ask({ t: 'create', v: 4 }, 'joined');
  // the key reaches a joiner through the QR or the beacon: the host reads it here as the app does, from the answer
  const first = await a.ask({ t: 'remove', seat: 1 }, 'removed');
  const g = r.dial();
  const gj = await g.ask({ t: 'join', room: `${first.invite}~${first.key}`, v: 4 }, 'joined');
  assert.equal(gj.room, h.room);
  const second = await a.ask({ t: 'remove', seat: 1 }, 'removed');
  assert.notEqual(second.key, first.key);
  for (const code of [`${h.room}~${first.key}`, `${first.invite}~${first.key}`, `~${first.key}`, `${second.invite}~${first.key}`, h.room]) {
    const x = await r.dial().ask({ t: 'join', room: code, v: 4 });
    assert.equal(x.t, 'error', code);
  }
  assert.equal((await r.dial().ask({ t: 'join', room: `~${second.key}`, v: 4 })).t, 'joined');
});
