// SPDX-License-Identifier: GPL-3.0-or-later

// What somebody who holds the room code and nothing else cannot undo, and what a partner cannot say in the relay's name
// (docs/protocol.md "Rooms", "Removing a player"). Both relays.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { startRelay } from './relay-under-test.mjs';

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

function client(socks, port) {
  const sock = net.connect(port, '127.0.0.1');
  socks.push(sock);
  const got = [];
  let rest = '';
  sock.setEncoding('utf8');
  sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
  sock.on('error', () => {});
  const say = (m) => sock.write(`${JSON.stringify(m)}\n`);
  const next = async (type) => {
    for (let i = 0; i < 200; i++) {
      while (got.length) { const m = got.shift(); if (!type || m.t === type) return m; }
      await wait(10);
    }
    return undefined;
  };
  return { sock, say, next, got, ask: (m, type) => { say(m); return next(type); } };
}

async function pair(t) {
  const r = await startRelay({ remote: true }); // the portal's relay: loopback counts as another device
  const socks = [];
  t.after(() => { for (const x of socks) x.destroy(); return r.stop(); });
  const dial = () => client(socks, r.port);
  const a = dial();
  const host = await a.ask({ t: 'create', v: 4 }, 'joined');
  const b = dial();
  const guest = await b.ask({ t: 'join', room: host.room, v: 4 }, 'joined');
  await a.next('peer_joined');
  a.say({ t: 'hi', q: 0 });
  await b.next('hi');
  b.say({ t: 'hi', q: 0 });
  await a.next('hi');
  return { dial, a, b, host, guest, room: host.room };
}

test('the room code alone, in the away host\'s seat, cannot end the pair by leaving', async (t) => {
  const p = await pair(t);
  p.b.say({ t: 'gf', k: 1, i: 7 });
  await p.a.next('gf');
  p.a.sock.destroy();
  assert.deepEqual(await p.b.next('peer_left'), { t: 'peer_left' });
  const x = p.dial();
  const sat = await x.ask({ t: 'join', room: p.room, seat: 0, v: 4 }, 'joined');
  assert.equal(sat.vk, undefined);
  await p.b.next('peer_joined');
  x.say({ t: 'leave' });
  assert.deepEqual(await p.b.next(), { t: 'peer_left' }, 'as a dropped connection: the host is still expected');
  const back = p.dial();
  const again = await back.ask({ t: 'join', room: p.room, seat: 0, k: p.host.vk, v: 4 });
  assert.deepEqual([again?.t, again?.host, again?.vk], ['joined', true, p.host.vk]);
  assert.deepEqual(await p.b.next(), { t: 'peer_joined' });
  back.say({ t: 'hi', q: 0 });
  assert.equal((await back.next('gf'))?.i, 7, 'what waited for the host still waits');
  // the host itself still ends it
  back.say({ t: 'leave' });
  assert.deepEqual(await p.b.next('peer_left'), { t: 'peer_left', quit: true });
  assert.equal((await p.b.next())?.t, 'promoted');
});

test('the room code alone cannot delete the room of a pair that is away', async (t) => {
  const p = await pair(t);
  p.b.say({ t: 'gf', k: 1, i: 7 });
  await p.a.next('gf');
  p.a.sock.destroy();
  await p.b.next('peer_left');
  p.b.sock.destroy();
  await wait(100);
  const x = p.dial();
  await x.ask({ t: 'join', room: p.room, seat: 0, v: 4 }, 'joined');
  x.say({ t: 'leave' });
  await wait(100);
  const back = p.dial();
  assert.equal((await back.ask({ t: 'join', room: p.room, seat: 0, k: p.host.vk, v: 4 }))?.t, 'joined');
  back.say({ t: 'hi', q: 0 });
  assert.equal((await back.next('gf'))?.i, 7);
});

test('a partner cannot answer in the relay\'s name', async (t) => {
  const p = await pair(t);
  for (const m of [{ t: 'ga', uid: 'ab'.repeat(8) }, { t: 'looked', peer: true }]) {
    assert.equal((await p.b.ask(m))?.code, 'bad_message', m.t);
  }
  p.b.say({ t: 'after' });
  assert.equal((await p.a.next())?.t, 'after');
});

// The guest's seat has a list of secrets, the first holder's and one for whoever sat there later with the code alone.
const say2 = async (p, extra) => {
  const x = p.dial();
  return [x, await x.ask({ t: 'join', room: p.room, v: 4, ...extra })];
};

test('the room code alone, in the away guest\'s seat, is not told the guest\'s secret and cannot come back over the guest', async (t) => {
  const p = await pair(t);
  p.a.say({ t: 'gf', k: 1, i: 7 });
  await p.b.next('gf');
  p.b.sock.destroy();
  await p.a.next('peer_left');
  const [x, sat] = await say2(p);
  assert.equal(sat.t, 'joined');
  assert.match(sat.vk, /^[0-9a-f]{24}$/);
  assert.notEqual(sat.vk, p.guest.vk);
  await p.a.next('peer_joined');
  const [back, again] = await say2(p, { seat: 1, k: p.guest.vk });
  assert.deepEqual([again.t, again.vk], ['joined', p.guest.vk]);
  await wait(50);
  assert.ok(x.sock.destroyed || x.sock.readyState !== 'open', 'the one who sat there is out');
  for (const how of [{ seat: 1, k: sat.vk }, { k: sat.vk }]) assert.equal((await say2(p, how))[1].code, 'no_such_room');
  assert.equal((await say2(p, { seat: 1 }))[1].code, 'room_full');
  back.say({ t: 'hi', q: 0 });
  assert.equal((await back.next('gf'))?.i, 7, 'what waited for the guest still waits');
});

test('a new partner invited with the same code comes back with a secret of its own', async (t) => {
  const p = await pair(t);
  p.b.sock.destroy();
  await p.a.next('peer_left');
  const [x, sat] = await say2(p);
  x.sock.destroy();
  await p.a.next('peer_left');
  // somebody else with the code gets a third one, and cannot come back over the new partner either
  const [, third] = await say2(p);
  assert.ok(third.vk && third.vk !== sat.vk && third.vk !== p.guest.vk);
  const [, back] = await say2(p, { seat: 1, k: sat.vk });
  assert.deepEqual([back.t, back.vk], ['joined', sat.vk]);
  assert.equal((await say2(p, { seat: 1, k: third.vk }))[1].code, 'no_such_room');
  // its viewers count as the room's
  assert.equal((await p.dial().ask({ t: 'view', room: p.room, seat: 1, pub: true, k: sat.vk })).t, 'viewing');
});

test('leaving the guest\'s seat after taking it with the code alone ends nothing', async (t) => {
  const p = await pair(t);
  p.b.sock.destroy();
  await p.a.next('peer_left');
  const [x, sat] = await say2(p);
  await p.a.next('peer_joined');
  x.say({ t: 'leave' });
  assert.deepEqual(await p.a.next(), { t: 'peer_left' });
  assert.equal((await say2(p, { seat: 1, k: sat.vk }))[1].code, 'no_such_room', 'its own secret went with it');
  assert.equal((await say2(p, { seat: 1, k: p.guest.vk }))[1].vk, p.guest.vk);
});

test('the secrets given to the code alone are few: the newest makes way, never the first ones', async (t) => {
  const p = await pair(t);
  p.b.sock.destroy();
  await p.a.next('peer_left');
  const given = [];
  for (let i = 0; i < 8; i++) {
    const [x, sat] = await say2(p);
    given.push(sat.vk);
    x.sock.destroy();
    await p.a.next('peer_left');
  }
  assert.equal(new Set(given).size, 8);
  assert.equal((await say2(p, { seat: 1, k: given[6] }))[1].code, 'no_such_room');
  assert.equal((await say2(p, { seat: 1, k: given[0] }))[1].vk, given[0]);
  assert.equal((await say2(p, { seat: 1, k: p.guest.vk }))[1].vk, p.guest.vk);
});

test('the host\'s Remove drops every secret of the seat, and a promoted partner keeps the one it holds', async (t) => {
  const p = await pair(t);
  p.b.sock.destroy();
  await p.a.next('peer_left');
  const [x, sat] = await say2(p);
  await p.a.next('peer_joined');
  p.a.say({ t: 'leave' });
  assert.equal((await x.next('promoted'))?.t, 'promoted');
  const [y, back] = await say2(p, { seat: 0, k: sat.vk });
  assert.deepEqual([back.t, back.host, back.vk], ['joined', true, sat.vk]);
  const [, next] = await say2(p);
  const gone = await y.ask({ t: 'remove', seat: 1 }, 'removed');
  assert.equal(gone.seat, 1);
  assert.equal((await say2(p, { seat: 1, k: next.vk }))[1].code, 'no_such_room');
});

test('the third seat follows the same rule', async (t) => {
  const r = await startRelay({ remote: true });
  const socks = [];
  t.after(() => { for (const x of socks) x.destroy(); return r.stop(); });
  const p = { dial: () => client(socks, r.port) };
  const a = p.dial();
  p.room = (await a.ask({ t: 'create', n: 3, v: 4 }, 'joined')).room;
  await say2(p);
  const [c, third] = await say2(p);
  assert.equal(third.seat, 2);
  c.sock.destroy();
  await a.next('peer_left');
  const [, sat] = await say2(p, { seat: 2 });
  assert.equal(sat.seat, 2);
  assert.notEqual(sat.vk, third.vk);
  assert.equal((await say2(p, { seat: 2, k: third.vk }))[1].vk, third.vk);
  assert.equal((await say2(p, { seat: 2, k: sat.vk }))[1].code, 'no_such_room');
});
