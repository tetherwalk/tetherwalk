// SPDX-License-Identifier: GPL-3.0-or-later

// `look` asks how a room stands without taking a seat (docs/protocol.md "Look"). Both relays.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { RELAY, startRelay } from './relay-under-test.mjs';
import { createServer } from './server.mjs';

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
  const next = async () => {
    for (let i = 0; i < 300; i++) {
      if (got.length) return got.shift();
      await wait(10);
    }
    return undefined;
  };
  const closed = async () => { for (let i = 0; i < 400 && !gone; i++) await wait(10); return gone; };
  return { sock, say, next, got, closed, ask: (m) => { say(m); return next(); } };
}

async function relay(t, opts) {
  const r = await startRelay(opts);
  const socks = [];
  t.after(() => { for (const x of socks) x.destroy(); return r.stop(); });
  return { ...r, dial: () => client(socks, r.port) };
}

test('look: answers how the room stands, takes no seat, tells nobody, and the connection ends', async (t) => {
  const r = await relay(t);
  const host = r.dial();
  const h = await host.ask({ t: 'create', v: 4 });
  const first = r.dial();
  assert.deepEqual(await first.ask({ t: 'look', room: h.room.toLowerCase(), name: 'Ann' }), { t: 'looked', peer: true });
  assert.equal(await first.closed(), true);
  await wait(150);
  assert.deepEqual(host.got, []);
  const guest = r.dial();
  assert.equal((await guest.ask({ t: 'join', room: h.room, v: 4 })).t, 'joined');
  await wait(150);
  assert.deepEqual(host.got.splice(0).map((m) => m.t), ['peer_joined']);
  const full = r.dial();
  assert.equal((await full.ask({ t: 'look', room: h.room })).code, 'room_full');
  assert.equal(await full.closed(), true);
  await wait(150);
  assert.deepEqual(host.got, []);
});

test('look: a room with its host away says so, and a seat secret does not take the seat over', async (t) => {
  const r = await relay(t);
  const host = r.dial();
  const h = await host.ask({ t: 'create', v: 4 });
  assert.deepEqual(await r.dial().ask({ t: 'look', room: h.room, k: h.vk }), { t: 'looked', peer: false });
  await wait(100);
  assert.equal(host.sock.destroyed, false);
  assert.deepEqual(await host.ask({ t: 'ping' }), { t: 'pong' });
  host.sock.destroy(); // dropped, not left: the room is kept
  await wait(100);
  assert.deepEqual(await r.dial().ask({ t: 'look', room: h.room }), { t: 'looked', peer: false });
});

test('look: an older guest keeps looking with a join', async (t) => {
  const r = await relay(t);
  const h = await r.dial().ask({ t: 'create', v: 4 });
  const old = r.dial();
  const j = await old.ask({ t: 'join', room: h.room });
  assert.deepEqual([j.t, j.peer], ['joined', true]);
});

// The codes of `n` tries of `type` at rooms that do not exist, each on a connection of its own, then at the room that does
async function tries(t, type, n) {
  let dial;
  const socks = [];
  if (RELAY === 'node') {
    const { server } = createServer({ exemptLoopback: false, maxRoomsPerIp: 0, maxConnsPerIp: 0 });
    await new Promise((res) => server.listen(0, '127.0.0.1', res));
    dial = () => client(socks, server.address().port);
    t.after(() => { for (const x of socks) x.destroy(); return new Promise((res) => server.close(res)); });
  } else {
    dial = (await relay(t, { singleRoom: true, remote: true })).dial;
  }
  const h = await dial().ask({ t: 'create', v: 4 });
  const codes = [];
  for (let i = 0; i < n; i++) codes.push((await dial().ask({ t: type, room: h.room === 'ZZZZ' ? 'YYYY' : 'ZZZZ' })).code);
  codes.push((await dial().ask({ t: type, room: h.room })).code);
  return codes;
}

test('look: wrong codes are counted and cut exactly as those of a join', async (t) => {
  const joins = await tries(t, 'join', 24);
  const looks = await tries(t, 'look', 24);
  assert.ok(joins.includes('no_such_room') && joins.at(-1) === 'too_many_attempts', String(joins));
  assert.deepEqual(looks, joins);
});
