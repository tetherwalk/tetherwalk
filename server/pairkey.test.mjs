// SPDX-License-Identifier: GPL-3.0-or-later

// The pair key (pairkeys.mjs): `pairkey` in a room of two, `meet` days later. The Node relay; the last test is the portal's relay
// refusing both (COOP_RELAY=godot).
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { createHash } from 'node:crypto';
import { mkdtempSync, rmSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { createServer } from './server.mjs';
import { RELAY, startRelay } from './relay-under-test.mjs';

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });
const sha = (s) => createHash('sha256').update(s).digest('hex');
const KEY = 'ab'.repeat(32);
const node = { skip: RELAY !== 'node' && 'Node relay only' };

function client(t, port) {
  const sock = net.connect(port, '127.0.0.1');
  t.after(() => sock.destroy());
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

async function relay(t, opts = {}) {
  const lines = [];
  const r = createServer({ log: (m) => lines.push(m), ...opts });
  await new Promise((ok) => { r.server.listen(0, '127.0.0.1', ok); });
  const { port } = r.server.address();
  t.after(() => { r.server.close(); });
  return { ...r, lines, dial: () => client(t, port) };
}

/** Two players in a room made by code, both told the other is there. */
async function pair(r) {
  const a = r.dial();
  const h = await a.ask({ t: 'create', v: 4 });
  const b = r.dial();
  const g = await b.ask({ t: 'join', room: h.room, v: 4 });
  await a.next('peer_joined');
  return { a, b, h, g, room: h.room };
}

/** Both ask; what each is answered. */
async function keys(a, b, haveA = '', haveB = '') {
  a.say({ t: 'pairkey', have: haveA });
  b.say({ t: 'pairkey', have: haveB });
  return [await a.next('pairkey'), await b.next('pairkey')];
}

const leaveBoth = async (...cs) => { for (const c of cs) c.say({ t: 'leave' }); await wait(40); };
const meet = (c, k, more = {}) => c.ask({ t: 'meet', k, v: 4, ...more });

test('a key is made once both ask, the same for both', node, async (t) => {
  const r = await relay(t);
  const { a, b } = await pair(r);
  a.say({ t: 'pairkey', have: '' });
  await wait(40);
  assert.equal(a.got.length + b.got.length, 0); // one asking is not enough, and nothing is forwarded
  b.say({ t: 'pairkey', have: '' });
  const [x, y] = [await a.next(), await b.next()];
  assert.match(x.k, /^[0-9a-f]{64}$/);
  assert.deepEqual(y, x);
});

test('the same key on both sides is kept; a mismatch gets a new one, at most one a minute', node, async (t) => {
  const r = await relay(t, { pairKeyGapMs: 150 });
  const { a, b } = await pair(r);
  const [{ k }] = await keys(a, b);
  for (let i = 0; i < 3; i++) assert.deepEqual(await keys(a, b, sha(k), sha(k).toUpperCase()), [{ t: 'pairkey', ok: true }, { t: 'pairkey', ok: true }]);
  // the key reached only one of them: not yet, then repaired
  const [w1, w2] = await keys(a, b, sha(k), '');
  assert.deepEqual([w1, w2], [{ t: 'pairkey', wait: 1 }, { t: 'pairkey', wait: 1 }]);
  await wait(180);
  const [x, y] = await keys(a, b, sha(k), '');
  assert.ok(x.k && x.k !== k);
  assert.equal(y.k, x.k);
  assert.deepEqual((await keys(a, b, sha(x.k), sha(x.k)))[0], { t: 'pairkey', ok: true });
});

test('after one player comes back, both have to ask again', node, async (t) => {
  const r = await relay(t);
  const { a, b, g, room } = await pair(r);
  a.say({ t: 'pairkey', have: '' });
  await wait(30);
  b.sock.destroy();
  await a.next('peer_left');
  const b2 = r.dial();
  await b2.ask({ t: 'join', room, k: g.vk, v: 4 });
  await a.next('peer_joined');
  b2.say({ t: 'pairkey', have: '' });
  await wait(40);
  assert.equal(b2.got.length, 0);
  assert.ok((await a.ask({ t: 'pairkey', have: '' }, 'pairkey')).k);
});

test('somebody in the guest\'s seat with the code alone does not end the pair\'s key', node, async (t) => {
  const r = await relay(t);
  const p = await pair(r);
  const [{ k }] = await keys(p.a, p.b);
  p.b.sock.destroy();
  await p.a.next('peer_left');
  const x = r.dial();
  await x.ask({ t: 'join', room: p.room, v: 4 }, 'joined');
  await p.a.next('peer_joined');
  x.say({ t: 'pairkey', have: '' });
  p.a.say({ t: 'pairkey', have: sha(k) });
  await wait(60);
  assert.ok(![...x.got, ...p.a.got].some((m) => m.t === 'pairkey'), 'no new key is made');
  const back = await meet(r.dial(), k, { seat: 1, sk: p.g.vk });
  assert.deepEqual([back.room, back.vk], [p.room, p.g.vk]);
});

for (const first of ['host', 'guest', 'both at once']) {
  test(`the room is gone: the two meet in one room (${first} first)`, node, async (t) => {
    const r = await relay(t);
    const p = await pair(r);
    const [{ k }] = await keys(p.a, p.b);
    await leaveBoth(p.a, p.b);
    assert.equal(r.rooms.size, 0);
    const host = r.dial();
    const guest = r.dial();
    let h;
    let g;
    if (first === 'host') { h = await meet(host, k, { seat: 0 }); g = await meet(guest, k, { seat: 1 }); }
    else if (first === 'guest') { g = await meet(guest, k, { seat: 1 }); h = await meet(host, k, { seat: 0 }); }
    else [h, g] = await Promise.all([meet(host, k, { seat: 0 }), meet(guest, k, { seat: 1 })]);
    assert.deepEqual([h.t, g.t, h.host, g.host], ['joined', 'joined', true, false]);
    assert.equal(h.room, g.room);
    assert.match(h.vk, /^[0-9a-f]{24}$/);
    assert.equal(r.rooms.size, 1);
    // and they hold the same key still
    assert.deepEqual((await keys(host, guest, sha(k), sha(k)))[0], { t: 'pairkey', ok: true });
  });
}

test('without a seat, the first to meet hosts and the second takes the other', node, async (t) => {
  const r = await relay(t);
  const h = await meet(r.dial(), KEY);
  const g = await meet(r.dial(), KEY.toUpperCase());
  assert.deepEqual([h.host, g.host, g.peer, g.room], [true, false, true, h.room]);
});

test('two who already hold one key bind it to a room entered by code', node, async (t) => {
  const r = await relay(t);
  const p = await pair(r);
  assert.deepEqual((await keys(p.a, p.b, sha(KEY), sha(KEY)))[0], { t: 'pairkey', ok: true });
  p.b.sock.destroy();
  await p.a.next('peer_left');
  const back = await meet(r.dial(), KEY);
  assert.deepEqual([back.room, back.host, back.peer], [p.room, false, true]);
});

test('a kept room with deliveries: meet gives the own seat and they arrive once', node, async (t) => {
  const r = await relay(t);
  const p = await pair(r);
  const [{ k }] = await keys(p.a, p.b);
  p.b.sock.destroy();
  await p.a.next('peer_left');
  p.a.say({ t: 'gf', k: 1, i: 13, n: 1 });
  await wait(30);
  p.a.sock.destroy();
  await wait(40);
  const guest = r.dial();
  const g = await meet(guest, k, { sk: p.g.vk }); // no seat named: the secret says which
  assert.deepEqual([g.room, g.host, g.vk], [p.room, false, p.g.vk]);
  guest.say({ t: 'hi', q: 0 });
  assert.equal((await guest.next('gf')).id, 1);
  guest.say({ t: 'sd', n: 1, q: 1 });
  guest.say({ t: 'hi', q: 1 });
  await wait(40);
  assert.ok(!guest.got.some((m) => m.t === 'gf'));
});

test('a stale seat secret in meet is ignored, not counted as a guess', node, async (t) => {
  const r = await relay(t, { exemptLoopback: false, badJoinsMax: 1 });
  const p = await pair(r);
  const [{ k }] = await keys(p.a, p.b);
  p.b.sock.destroy();
  await p.a.next('peer_left');
  for (let i = 0; i < 3; i++) {
    const c = r.dial();
    assert.equal((await meet(c, k, { sk: 'ff'.repeat(12) })).t, 'joined');
    c.sock.destroy();
    await wait(30);
  }
});

test('a third device with the key gets room_full, throws nobody out, and it counts like a wrong code', node, async (t) => {
  const r = await relay(t, { exemptLoopback: false, badJoinsMax: 2 });
  const p = await pair(r);
  const [{ k }] = await keys(p.a, p.b);
  const c = r.dial();
  assert.equal((await meet(c, k)).code, 'room_full');
  assert.equal((await meet(c, k, { seat: 0, sk: 'ff'.repeat(12) })).code, 'room_full');
  assert.equal((await meet(c, k, { seat: 1 })).code, 'too_many_attempts');
  assert.equal((await meet(c, k)).code, 'too_many_attempts');
  await wait(30);
  assert.equal(p.a.got.length + p.b.got.length, 0);
  assert.ok(!p.a.sock.destroyed && !p.b.sock.destroyed);
  assert.equal((await meet(r.dial(), k, { sk: p.g.vk })).t, 'joined');
});

test('two rooms under one key: a player there, else deliveries waiting; neither loses anything', node, async (t) => {
  const r = await relay(t);
  const old = await pair(r);
  await keys(old.a, old.b, sha(KEY), sha(KEY));
  old.b.sock.destroy();
  await old.a.next('peer_left');
  old.a.say({ t: 'gf', k: 1, i: 13, n: 1 });
  await wait(30);
  old.a.sock.destroy();
  await wait(40);
  const fresh = await pair(r); // another evening, by code
  await keys(fresh.a, fresh.b, sha(KEY), sha(KEY));
  fresh.b.sock.destroy();
  await fresh.a.next('peer_left');
  const b = r.dial();
  assert.equal((await meet(b, KEY)).room, fresh.room); // the partner is in the new one
  b.sock.destroy();
  fresh.a.sock.destroy();
  await wait(40);
  const guest = r.dial(); // nobody anywhere: the one with something waiting
  assert.equal((await meet(guest, KEY, { seat: 1 })).room, old.room);
  guest.say({ t: 'hi', q: 0 });
  assert.equal((await guest.next('gf')).id, 1);
  assert.ok(r.rooms.has(fresh.room));
});

test('the partner who left can meet the one who stayed', node, async (t) => {
  const r = await relay(t);
  const p = await pair(r);
  const [{ k }] = await keys(p.a, p.b);
  p.a.say({ t: 'leave' }); // the host leaves: the guest is promoted and waits
  await p.b.next('promoted');
  const back = await meet(r.dial(), k, { seat: 0 });
  assert.deepEqual([back.room, back.host, back.peer], [p.room, false, true]);
});

test('the state file brings the pair back, and neither it nor the log holds the key', node, async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'relay-pair-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const file = join(dir, 'rooms.json');
  const r = await relay(t);
  const p = await pair(r);
  const [{ k }] = await keys(p.a, p.b);
  r.saveState(file);
  const text = readFileSync(file, 'utf8');
  const said = r.lines.join('\n');
  // nothing in the file or the log is the key, or its hash (which `pairkey` takes as proof of holding it)
  for (const secret of [k, sha(k)]) assert.ok(!text.includes(secret) && !said.includes(secret));
  assert.ok(text.includes(sha(sha(k))) && !said.includes(sha(sha(k))));
  const s = await relay(t);
  s.loadState(file);
  const back = await meet(s.dial(), k, { sk: p.g.vk });
  assert.deepEqual([back.room, back.host], [p.room, false]);
  assert.equal(s.rooms.size, 1);
});

test('meet passes the same checks as create when it has to make the room', node, async (t) => {
  const r = await relay(t, { exemptLoopback: false, maxRoomsPerIp: 1, minProto: 4 });
  assert.equal((await r.dial().ask({ t: 'meet', k: KEY, v: 3 })).code, 'update_required');
  assert.equal((await meet(r.dial(), KEY)).t, 'joined');
  assert.equal((await meet(r.dial(), 'cd'.repeat(32))).code, 'too_many_rooms');
  assert.equal((await meet(r.dial(), KEY)).t, 'joined'); // an existing room is no new one
  const s = await relay(t, { maxRooms: 1 });
  assert.equal((await meet(s.dial(), KEY)).t, 'joined');
  assert.equal((await meet(s.dial(), 'cd'.repeat(32))).code, 'server_busy');
  const m = await relay(t);
  const h = await meet(m.dial(), KEY);
  m.setMaintenance(true);
  assert.equal((await meet(m.dial(), 'cd'.repeat(32))).code, 'maintenance');
  assert.equal((await meet(m.dial(), KEY)).room, h.room);
});

test('malformed input, the wrong moment and rooms of three', node, async (t) => {
  const r = await relay(t);
  const lone = r.dial();
  assert.equal((await lone.ask({ t: 'pairkey', have: '' })).code, 'not_in_room');
  for (const k of [undefined, '', 'ab', 'zz'.repeat(32), 5, [KEY]]) assert.equal((await lone.ask({ t: 'meet', k })).code, 'bad_message');
  assert.equal(r.rooms.size, 0);
  const p = await pair(r);
  for (const have of [undefined, 'ab', 5, null]) assert.equal((await p.a.ask({ t: 'pairkey', have })).code, 'bad_message');
  assert.equal((await meet(p.a, KEY)).code, 'already_in_room');
  const c = r.dial();
  const trio = await c.ask({ t: 'create', n: 3 });
  assert.equal((await c.ask({ t: 'pairkey', have: '' }, 'error')).code, 'not_available');
  assert.equal((await c.ask({ t: 'meet', k: KEY, v: 4 }, 'error')).code, 'not_available');
  assert.ok(r.rooms.has(trio.room));
});

test('the portal relay refuses pairkey and meet, and forwards neither', { skip: RELAY !== 'godot' && 'portal relay only' }, async (t) => {
  const s = await startRelay();
  t.after(() => s.stop());
  const a = client(t, s.port);
  const h = await a.ask({ t: 'create' });
  const b = client(t, s.port);
  await b.ask({ t: 'join', room: h.room });
  await a.next('peer_joined');
  assert.equal((await a.ask({ t: 'pairkey', have: '' })).code, 'not_available');
  assert.equal((await client(t, s.port).ask({ t: 'meet', k: KEY })).code, 'not_available');
  assert.equal((await a.ask({ t: 'ping' })).t, 'pong');
  assert.equal(b.got.length, 0);
});

const waiting = (c, k, more = {}) => c.ask({ t: 'waiting', have: sha(k), ...more }, 'waiting');

test('waiting: only the holder of the pair key learns whether somebody is in the room, and nothing is made or joined', node, async (t) => {
  const r = await relay(t);
  const { a, b } = await pair(r);
  const k = (await keys(a, b))[0]?.k;
  assert.ok(k, 'the pair was given a key');
  const c = r.dial();
  assert.deepEqual(await waiting(c, k), { t: 'waiting', here: true });
  assert.deepEqual(await waiting(c, KEY), { t: 'waiting', here: false });
  assert.equal((await c.ask({ t: 'waiting', have: 'no' }, 'error')).code, 'bad_message');
  assert.equal((await c.ask({ t: 'waiting', k }, 'error')).code, 'bad_message', 'the key itself is not what is asked with');
  assert.equal((await a.ask({ t: 'waiting', have: sha(k) }, 'error')).code, 'already_in_room');
  assert.equal(a.got.some((m) => m.t === 'peer_joined'), false, 'asking joins nothing');
  a.say({ t: 'leave' });
  b.say({ t: 'leave' });
  await wait(100);
  assert.deepEqual(await waiting(c, k), { t: 'waiting', here: false });
});

test('waiting: the asker\'s own seat, held by an old connection or another device, is not the partner', node, async (t) => {
  const r = await relay(t);
  const { a, b, h, g } = await pair(r);
  const [{ k }] = await keys(a, b);
  a.sock.destroy(); // the host is gone; the guest's connection is still held when its player asks
  await b.next('peer_left');
  const c = r.dial();
  const here = async (more) => (await waiting(c, k, more)).here;
  assert.equal(await here({ seat: 1, sk: g.vk }), false);
  assert.equal(await here({ seat: 1 }), false, 'another device, that knows only its seat');
  assert.equal(await here({ seat: 0, sk: g.vk }), false, 'the secret says which seat, whatever number was kept');
  assert.equal(await here({ sk: g.vk }), false);
  assert.equal(await here({ seat: 0, sk: h.vk }), true, 'the other one asks');
  assert.equal(await here({ seat: 0, sk: 'ff'.repeat(12) }), true, 'a secret of a room since forgotten names no seat here');
  assert.equal(await here(), true, 'a device that names no seat cannot be told apart');
});

test('waiting: the host left and its partner, moved to seat 0, is still seen', node, async (t) => {
  const r = await relay(t);
  const { a, b, h } = await pair(r);
  const [{ k }] = await keys(a, b);
  a.say({ t: 'leave' });
  await b.next('promoted');
  assert.equal((await waiting(r.dial(), k, { seat: 0, sk: h.vk })).here, true, 'the app keeps its old number and a secret that is gone');
});

test('waiting: a pair whose room the operator closed is told nobody is there, also with a new room of theirs', node, async (t) => {
  const r = await relay(t);
  r.closeRoom((await meet(r.dial(), KEY)).room);
  const { a, b } = await pair(r);
  assert.deepEqual((await keys(a, b, sha(KEY), sha(KEY)))[0], { t: 'pairkey', ok: true });
  assert.equal((await waiting(r.dial(), KEY)).here, false);
});
