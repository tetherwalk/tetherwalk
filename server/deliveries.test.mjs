// SPDX-License-Identifier: GPL-3.0-or-later

// Deliveries named by their sender (`gf` with `uid`): the relay answers `ga` once it holds one and never delivers it twice.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { mkdtempSync, rmSync, readFileSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createServer } from './server.mjs';
import { startRelay, RELAY } from './relay-under-test.mjs';

const nodeOnly = { skip: RELAY !== 'node' && 'the Local game\'s relay keeps no state file and caps no queue' };
const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });
const uid = (n) => n.toString(16).padStart(16, '0');
const socks = new Set();
const servers = new Set();
let relay;

before(async () => { relay = await startRelay(); });
after(async () => {
  for (const s of socks) s.destroy();
  for (const s of servers) s.close();
  await relay?.stop();
});

async function dial(port = relay.port) {
  const sock = net.connect(port, '127.0.0.1');
  socks.add(sock);
  sock.setEncoding('utf8');
  sock.on('error', () => {});
  const got = [];
  let rest = '';
  sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
  await new Promise((r) => sock.once('connect', r));
  const c = {
    sock, got,
    say(m) { sock.write(`${JSON.stringify(m)}\n`); },
    async next(type) {
      for (let i = 0; i < 3000; i++) { // generous, for a loaded machine
        const at = got.findIndex((m) => m.t === type);
        if (at >= 0) return got.splice(at, 1)[0];
        await wait(10);
      }
      assert.fail(`no ${type}; got ${JSON.stringify(got)}`);
    },
    async ask(m, type) { c.say(m); return c.next(type); },
    // everything the relay had to say so far is in `got` once its pong is
    async settle() { c.say({ t: 'ping' }); await c.next('pong'); },
    all(type) { return got.filter((m) => m.t === type); },
    async drop() { sock.destroy(); await wait(80); },
  };
  return c;
}

async function pair(port) {
  const host = await dial(port);
  const h = await host.ask({ t: 'create', v: 4 }, 'joined');
  const guest = await dial(port);
  const g = await guest.ask({ t: 'join', room: h.room, v: 4 }, 'joined');
  for (const c of [host, guest]) { c.say({ t: 'hi', n: 0, q: 0 }); await c.settle(); c.got.length = 0; }
  return { host, guest, room: h.room, hk: h.vk, gk: g.vk };
}

const gift = (i, u, more = {}) => ({ t: 'gf', k: 1, i, n: 1, b: 0, ...(u === undefined ? {} : { uid: u }), ...more });

// what `to` got of deliveries, after `from`'s lines so far have been handled
async function received(from, to) {
  await from.settle();
  await to.settle();
  const out = to.all('gf');
  for (let i = to.got.length - 1; i >= 0; i--) if (to.got[i].t === 'gf') to.got.splice(i, 1);
  return out;
}

test('a delivery with uid is answered ga and reaches the receiver without it; a repeat is answered and not delivered', async () => {
  const p = await pair();
  p.host.say(gift(13, uid(1), { u: true })); // `u` is the game's own field ("only if they lack it") and travels on
  assert.deepEqual(await p.host.next('ga'), { t: 'ga', uid: uid(1) });
  const first = await received(p.host, p.guest);
  assert.deepEqual(first, [{ t: 'gf', k: 1, i: 13, n: 1, b: 0, u: true, id: 1 }]);
  p.host.say(gift(13, uid(1), { u: true }));
  assert.deepEqual(await p.host.next('ga'), { t: 'ga', uid: uid(1) });
  assert.deepEqual(await received(p.host, p.guest), []);
  p.guest.say(gift(14, uid(1))); // each seat has its own memory
  await p.guest.next('ga');
  assert.equal((await received(p.guest, p.host)).length, 1);
});

test('without uid nothing changes, and a bad uid is a bad_message', async () => {
  const p = await pair();
  p.host.say(gift(1));
  p.host.say(gift(1));
  assert.deepEqual((await received(p.host, p.guest)).map((m) => m.id), [1, 2]);
  assert.deepEqual(p.host.all('ga'), []);
  for (const bad of ['abc', 'g'.repeat(16), '0'.repeat(33), 12345678, null, true, ['00000000']]) {
    const e = await p.host.ask(gift(2, bad), 'error');
    assert.equal(e.code, 'bad_message', JSON.stringify(bad));
  }
  assert.deepEqual(await received(p.host, p.guest), []);
  assert.deepEqual(p.host.all('ga'), []);
});

test('a client that says ga:true is told the relay answers ga; one that does not is answered as before', async () => {
  const a = await dial();
  const h = await a.ask({ t: 'create', v: 4, ga: true }, 'joined');
  assert.equal(h.ga, true);
  const b = await dial();
  assert.equal('ga' in await b.ask({ t: 'join', room: h.room, v: 4 }, 'joined'), false);
});

test('the memory survives a drop, and keeps the last 256', async () => {
  const p = await pair();
  p.host.say(gift(1, uid(1)));
  await p.host.next('ga');
  await p.host.drop();
  const back = await dial();
  await back.ask({ t: 'join', room: p.room, seat: 0, v: 4, k: p.hk }, 'joined');
  back.say({ t: 'hi', n: 0, q: 0 });
  back.say(gift(1, uid(1)));
  await back.next('ga');
  assert.equal((await received(back, p.guest)).length, 1, 'the first one only');
  for (let n = 2; n <= 256; n++) back.say(gift(n, uid(n)));
  assert.equal((await received(back, p.guest)).length, 255);
  back.say(gift(1, uid(1)));
  assert.equal((await received(back, p.guest)).length, 0, 'still remembered: 256 after it, itself included');
  back.say(gift(257, uid(257)));
  back.say(gift(1, uid(1)));
  assert.equal((await received(back, p.guest)).length, 2, 'the oldest is forgotten past 256');
});

test('leaving on purpose takes the memory with it; a promoted guest keeps its own', async () => {
  const p = await pair();
  p.guest.say(gift(1, uid(7)));
  await p.guest.next('ga');
  p.host.say(gift(1, uid(8)));
  await p.host.next('ga');
  p.host.say({ t: 'leave' });
  await p.guest.next('promoted');
  p.guest.got.length = 0; // the host's gift above is not counted below
  const next = await dial();
  await next.ask({ t: 'join', room: p.room, v: 4 }, 'joined');
  next.say({ t: 'hi', n: 0, q: 0 });
  await next.settle();
  p.guest.say(gift(1, uid(7))); // now seat 0
  await p.guest.next('ga');
  assert.deepEqual(await received(p.guest, next), []);
  next.say(gift(2, uid(8))); // seat 1 again, another player
  await next.next('ga');
  assert.equal((await received(next, p.guest)).length, 1);
  next.say({ t: 'leave' });
  await p.guest.next('peer_left');
  const third = await dial();
  await third.ask({ t: 'join', room: p.room, v: 4 }, 'joined');
  third.say({ t: 'hi', n: 0, q: 0 });
  await third.settle();
  third.say(gift(3, uid(8)));
  await third.next('ga');
  assert.equal((await received(third, p.guest)).length, 1, 'the seat was left on purpose: nothing of it is remembered');
});

test('a room of three: one receiver, the repeat answered', async () => {
  const a = await dial();
  const h = await a.ask({ t: 'create', n: 3, v: 4 }, 'joined');
  const seats = [a, await dial(), await dial()];
  for (const c of seats.slice(1)) await c.ask({ t: 'join', room: h.room, v: 4 }, 'joined');
  for (const c of seats) { c.say({ t: 'hi', n: 0, q: 0 }); await c.settle(); c.got.length = 0; }
  a.say(gift(5, uid(1), { to: 2 }));
  await a.next('ga');
  a.say(gift(5, uid(1), { to: 2 }));
  await a.next('ga');
  assert.deepEqual(await received(a, seats[2]), [{ t: 'gf', k: 1, i: 5, n: 1, b: 0, to: 2, from: 0, id: 1 }]);
  assert.deepEqual(await received(a, seats[1]), []);
  a.say(gift(6, uid(2))); // to both others
  await a.next('ga');
  a.say(gift(6, uid(2)));
  await a.next('ga');
  for (const c of [seats[1], seats[2]]) assert.equal((await received(a, c)).length, 1);
});

// ---- the Node relay only: the queue caps and the state file ----

async function own(opts = {}) {
  const made = createServer(opts);
  servers.add(made.server);
  await new Promise((r) => made.server.listen(0, '127.0.0.1', r));
  return { ...made, port: made.server.address().port };
}

test('a full queue: no ga, the error names the delivery, the connection stays and it can be sent later', nodeOnly, async () => {
  const s = await own({ maxQueueItems: 2 });
  const p = await pair(s.port);
  for (const n of [1, 2]) { p.host.say(gift(n, uid(n))); await p.host.next('ga'); }
  const e = await p.host.ask(gift(3, uid(3)), 'error');
  assert.deepEqual([e.code, e.uid], ['queue_full', uid(3)]);
  assert.deepEqual(p.host.all('ga'), []);
  p.host.say(gift(1, uid(1))); // one it already holds is still answered
  await p.host.next('ga');
  await received(p.host, p.guest);
  p.guest.say({ t: 'sd', n: 1, q: 2 });
  await p.guest.settle();
  p.host.say(gift(3, uid(3)));
  await p.host.next('ga');
  assert.deepEqual((await received(p.host, p.guest)).map((m) => [m.i, m.id]), [[3, 3]]);
});

test('a full queue in a room of three: neither receiver gets it', nodeOnly, async () => {
  const s = await own({ maxQueueItems: 1 });
  const a = await dial(s.port);
  const h = await a.ask({ t: 'create', n: 3, v: 4 }, 'joined');
  const seats = [a, await dial(s.port), await dial(s.port)];
  for (const c of seats.slice(1)) await c.ask({ t: 'join', room: h.room, v: 4 }, 'joined');
  for (const c of seats) { c.say({ t: 'hi', n: 0, q: 0 }); await c.settle(); c.got.length = 0; }
  a.say(gift(1, uid(1), { to: 2 }));
  await a.next('ga');
  assert.equal((await a.ask(gift(2, uid(2)), 'error')).uid, uid(2));
  assert.deepEqual(await received(a, seats[1]), []);
});

async function saved(t, opts = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'relay-ga-'));
  const s = await own(opts);
  const file = join(dir, 'rooms.json');
  const writer = s.persist(file, { urgentMs: opts.urgentMs ?? 300, slowMs: 60_000 });
  t.after(() => { writer.stop(); rmSync(dir, { recursive: true, force: true }); });
  const onDisk = (u) => existsSync(file) && readFileSync(file, 'utf8').includes(u);
  return { ...s, file, onDisk };
}

test('with a state file, the ga of a delivery that waits for its receiver goes out once it is on disk', nodeOnly, async (t) => {
  const s = await saved(t);
  const p = await pair(s.port);
  await p.guest.drop();
  p.host.say(gift(1, uid(1)));
  p.host.say(gift(1, uid(1))); // asked again before it is written: still not told
  await p.host.settle();
  assert.deepEqual(p.host.all('ga'), []);
  await p.host.next('ga');
  assert.ok(s.onDisk(uid(1)), 'written before the answer');
});

test('with a state file, a delivery forwarded at once is answered at once', nodeOnly, async (t) => {
  const s = await saved(t, { urgentMs: 60_000 });
  const p = await pair(s.port);
  p.host.say(gift(1, uid(1)));
  await p.host.settle();
  assert.equal(p.host.all('ga').length, 1);
});

test('with a state file, the receiver\'s hi takes a waiting delivery and the ga goes with it', nodeOnly, async (t) => {
  const s = await saved(t, { urgentMs: 60_000 });
  const p = await pair(s.port);
  await p.guest.drop();
  p.host.say(gift(1, uid(1)));
  await p.host.settle();
  assert.deepEqual(p.host.all('ga'), []);
  const back = await dial(s.port);
  await back.ask({ t: 'join', room: p.room, seat: 1, v: 4, k: p.gk }, 'joined');
  back.say({ t: 'hi', n: 0, q: 0 });
  await back.next('gf');
  await p.host.next('ga');
});

test('a room put away and joined again keeps the memory', nodeOnly, async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() }); // the room grows old when the test says so, not when the machine is slow
  const s = await own({ roomIdleMs: 300 });
  const p = await pair(s.port);
  p.host.say(gift(1, uid(1)));
  await p.host.next('ga');
  t.mock.timers.tick(1000);
  await p.host.next('error'); // room_idle
  await wait(100);
  const back = await dial(s.port);
  await back.ask({ t: 'join', room: p.room, seat: 0, v: 4, k: p.hk }, 'joined');
  back.say(gift(1, uid(1)));
  await back.next('ga');
  assert.equal(s.kept().queued, 1);
});
