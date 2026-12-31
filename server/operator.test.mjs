// SPDX-License-Identifier: GPL-3.0-or-later

// What a public relay needs from the one who runs it: rooms nobody comes back to go away by themselves, one player's guessing behind a
// shared address does not keep a returning pair out, no line of the log carries what a player sent, and the operator can list the rooms
// and close one from the same machine. The Node relay only: the portal's GDScript relay serves the Local game.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { mkdtempSync, rmSync, statSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { createHash } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { createServer } from './server.mjs';

const run = promisify(execFile);
const stops = new Set();
after(async () => { for (const stop of stops) await stop(); });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function start(opts = {}) {
  const lines = [];
  const relay = createServer({ exemptLoopback: false, log: (m) => lines.push(m), ...opts });
  await new Promise((r) => relay.server.listen(0, '127.0.0.1', r));
  const clients = [];
  const stop = async () => {
    stops.delete(stop);
    for (const c of clients) c.sock.destroy();
    await new Promise((r) => relay.server.close(r));
  };
  stops.add(stop);
  const dial = () => {
    const sock = net.connect(relay.server.address().port, '127.0.0.1');
    sock.setEncoding('utf8');
    const c = { sock, got: [], waiters: [], closed: false };
    let buf = '';
    sock.on('data', (d) => {
      buf += d;
      for (let nl; (nl = buf.indexOf('\n')) >= 0;) {
        const m = JSON.parse(buf.slice(0, nl));
        buf = buf.slice(nl + 1);
        const w = c.waiters.shift();
        if (w) w(m); else c.got.push(m);
      }
    });
    sock.on('close', () => { c.closed = true; });
    sock.on('error', () => {});
    c.say = (m) => sock.write(JSON.stringify(m) + '\n');
    c.next = () => c.got.length ? Promise.resolve(c.got.shift()) : new Promise((res, rej) => {
      const timer = setTimeout(() => rej(new Error('timed out waiting for a message')), 30_000);
      c.waiters.push((m) => { clearTimeout(timer); res(m); });
    });
    c.ask = (m) => { c.say(m); return c.next(); };
    clients.push(c);
    return c;
  };
  return { ...relay, relay, lines, dial, stop };
}

const KEY = 'ab'.repeat(32);
const meet = (c, k = KEY, extra = {}) => c.ask({ t: 'meet', k, v: 2, ...extra });

test('a room nobody comes back to is gone after its time, with no new request to prompt it', async () => {
  const s = await start({ roomTtlMs: 200 });
  const a = s.dial();
  assert.equal((await a.ask({ t: 'create' })).t, 'joined');
  a.sock.destroy();
  await sleep(900);
  assert.equal(s.rooms.size, 0);
  await s.stop();
});

test('a neighbour guessing codes behind the same address does not keep a returning pair out', async () => {
  const s = await start({ badJoinsMax: 2 });
  const first = s.dial();
  assert.equal((await meet(first)).t, 'joined');
  const guesser = s.dial();
  let answer;
  for (let i = 0; i < 4; i++) answer = await guesser.ask({ t: 'join', room: `ZZZ${i}` }).then((m) => m.code, () => 'none');
  assert.equal(answer, 'too_many_attempts', 'the address is locked out');
  const back = await meet(s.dial(), KEY, { seat: 1 });
  assert.equal(back.t, 'joined', `the partner was answered ${back.code}`);
  await s.stop();
});

test('a message that breaks its handler is logged by the kind of error, never by what was sent', async () => {
  const s = await start();
  const a = s.dial();
  const e = await a.ask({ t: 'join', room: { toString: 'secret-words', valueOf: 'more' } });
  assert.equal(e.code, 'bad_message');
  assert.deepEqual(s.lines.filter((l) => l.startsWith('handler error')), ['handler error: TypeError']);
  await s.stop();
});

test('the operator lists the rooms with nothing that tells who is in them, and closes one', async (t) => {
  const { serveAdmin } = await import('./admin.mjs');
  const dir = mkdtempSync(join(tmpdir(), 'relay-admin-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const path = join(dir, 'admin.sock');
  const s = await start();
  const admin = await serveAdmin(s.relay, path, (m) => s.lines.push(m));
  t.after(() => admin.close());
  assert.equal(statSync(path).mode & 0o777, 0o600, 'only the relay\'s own user');

  const a = s.dial();
  assert.equal((await meet(a, KEY, { name: 'Alice', ga: true })).t, 'joined');
  const b = s.dial();
  const joined = await meet(b, KEY, { ga: true });
  assert.equal(joined.t, 'joined');
  await a.next();
  const other = s.dial();
  assert.equal((await other.ask({ t: 'create' })).t, 'joined');

  const cli = fileURLToPath(new URL('./admin.mjs', import.meta.url));
  const env = { ...process.env, ADMIN_SOCKET: path };
  const listed = (await run(process.execPath, [cli, 'list'], { env })).stdout;
  assert.match(listed, new RegExp(`${joined.room}\\s+2/2`));
  assert.match(listed, /2 rooms/);
  for (const hidden of ['127.0.0.1', 'Alice', KEY, joined.vk ?? KEY]) assert.ok(!listed.includes(hidden), `the list shows ${hidden}`);

  const closed = (await run(process.execPath, [cli, 'close', joined.room.toLowerCase()], { env })).stdout;
  assert.match(closed, /closed/);
  for (const c of [a, b]) assert.equal((await c.next()).code, 'room_closed');
  // as with a removed player, the line is given time to be read before the connection goes: a client or a bridge that sees the end at once
  // can drop what it had not read yet, and the player would never learn why
  await sleep(300);
  for (const c of [a, b]) assert.equal(c.closed, false);
  await sleep(100);
  assert.equal(s.rooms.size, 1, 'the other room stands');
  // neither the code nor the pair key brings it back
  assert.equal((await s.dial().ask({ t: 'join', room: joined.room })).code, 'no_such_room');
  assert.equal((await meet(s.dial())).code, 'no_such_room');
  assert.equal((await meet(s.dial(), 'cd'.repeat(32))).t, 'joined', 'other pairs meet as before');
  assert.ok(s.lines.includes('a room was closed by the operator'));
  assert.ok(!s.lines.some((l) => l.includes(joined.room) || l.includes(KEY)), 'no code or key in the log');

  await assert.rejects(run(process.execPath, [cli, 'close', 'NOSUCH'], { env }), /no such room/);
  await s.stop();
});

for (const how of ['an orderly stop', 'a crash']) {
  test(`the operator's closed mark of a pair is still there after ${how}`, async () => {
    const dir = mkdtempSync(join(tmpdir(), 'relay-closed-'));
    const file = join(dir, 'rooms.json');
    const s = await start();
    if (how === 'a crash') s.persist(file, { urgentMs: 20 });
    const joined = await meet(s.dial());
    assert.equal(s.closeRoom(joined.room), true);
    if (how === 'a crash') await sleep(300); else s.saveState(file);
    await s.stop();
    const next = await start();
    next.loadState(file);
    assert.equal((await meet(next.dial())).code, 'no_such_room');
    assert.equal((await meet(next.dial(), 'cd'.repeat(32))).t, 'joined', 'other pairs meet as before');
    next.saveState(file); // and the mark outlives a second restart
    await next.stop();
    const third = await start();
    third.loadState(file);
    assert.equal((await meet(third.dial())).code, 'no_such_room');
    await third.stop();
    rmSync(dir, { recursive: true, force: true });
  });
}

const scratch = (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'relay-closed-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return { dir, file: join(dir, 'rooms.json') };
};

// The operator closes while the file is being written: the room is already in it, and the mark goes at its end
test('a room saved beside its own closed mark does not come back, by code either', async (t) => {
  const { file } = scratch(t);
  const s = await start();
  const joined = await meet(s.dial());
  s.saveState(file);
  await s.stop();
  const state = JSON.parse(readFileSync(file, 'utf8'));
  state.closed = [[state.rooms[0].pair, Date.now() + 60_000]];
  writeFileSync(file, JSON.stringify(state));
  const next = await start();
  next.loadState(file);
  assert.equal((await next.dial().ask({ t: 'join', room: joined.room })).code, 'no_such_room');
  assert.equal((await meet(next.dial())).code, 'no_such_room');
  next.persist(file).stop();
  assert.deepEqual(JSON.parse(readFileSync(file, 'utf8')).rooms, [], 'and it leaves the disk');
  await next.stop();
});

test('an expired closed mark leaves the disk by itself, also one that ran out while the relay was off', async (t) => {
  const { file } = scratch(t);
  const marked = () => readFileSync(file, 'utf8').includes('"closed"');
  const s = await start({ closedPairMs: 600, badJoinsWindowMs: 200 });
  const writer = s.persist(file, { urgentMs: 20, slowMs: 50 });
  t.after(() => writer.stop());
  s.closeRoom((await meet(s.dial())).room);
  await sleep(200);
  assert.ok(marked());
  for (let i = 0; i < 300 && marked(); i++) await sleep(10);
  assert.ok(!marked(), 'gone from the disk with nothing else happening');
  s.closeRoom((await meet(s.dial())).room);
  s.saveState(file);
  assert.ok(marked());
  await s.stop();
  await sleep(700);
  const next = await start();
  next.loadState(file);
  next.persist(file).stop();
  assert.ok(!marked());
  await next.stop();
});

test('the operator hears "closed" once the mark is on disk, and is told when it is not', async (t) => {
  const { serveAdmin } = await import('./admin.mjs');
  const { dir, file } = scratch(t);
  const cli = fileURLToPath(new URL('./admin.mjs', import.meta.url));
  const close = async (stateFile, sock, opts) => {
    const s = await start();
    const writer = s.persist(stateFile, { urgentMs: 60_000, slowMs: 60_000 });
    t.after(() => writer.stop());
    const admin = await serveAdmin(s.relay, join(dir, sock), () => {}, opts);
    t.after(() => admin.close());
    const { room } = await meet(s.dial());
    return { room, said: (await run(process.execPath, [cli, 'close', room], { env: { ...process.env, ADMIN_SOCKET: join(dir, sock) } })).stdout };
  };
  const good = await close(file, 'a.sock');
  const state = JSON.parse(readFileSync(file, 'utf8'));
  assert.equal(state.closed.length, 1);
  assert.deepEqual(state.rooms, []);
  assert.doesNotMatch(good.said, /not saved/i);
  const bad = await close(join(dir, 'no', 'such', 'rooms.json'), 'b.sock', { saveWaitMs: 300 });
  assert.match(bad.said, /closed.*NOT saved/);
});

/** Two in a new room by code who show each other the key they already hold, so that the room carries it. */
async function byCode(s) {
  const a = s.dial();
  const h = await a.ask({ t: 'create', v: 4 });
  const b = s.dial();
  const g = await b.ask({ t: 'join', room: h.room, v: 4 });
  await a.next(); // peer_joined
  const have = createHash('sha256').update(KEY).digest('hex');
  a.say({ t: 'pairkey', have });
  assert.deepEqual(await b.ask({ t: 'pairkey', have }), { t: 'pairkey', ok: true });
  await a.next();
  return { a, b, h, g, room: h.room };
}

test('closing a room takes nothing from a later room of the same two, also after a restart', async (t) => {
  const { file } = scratch(t);
  const s = await start();
  assert.equal(s.closeRoom((await meet(s.dial())).room), true);
  const p = await byCode(s);
  p.b.sock.destroy();
  await p.a.next(); // peer_left
  p.a.say({ t: 'gf', k: 1, i: 13, n: 1 });
  await sleep(50);
  s.saveState(file);
  await s.stop();
  const next = await start();
  next.loadState(file);
  const back = next.dial();
  assert.equal((await back.ask({ t: 'join', room: p.room, k: p.g.vk, v: 4 })).t, 'joined');
  back.say({ t: 'hi', q: 0 });
  assert.equal((await back.next()).id, 1, 'what waited is still there');
  assert.equal((await meet(next.dial())).code, 'no_such_room', 'the pair is still not given a room by its key');
  await next.stop();
});

// The same as a write under way makes it: the rooms from before the close, the marks from after it
for (const [name, rooms] of [
  ['two rooms under one key', async (s) => [(await meet(s.dial())).room, (await byCode(s)).room]],
  ['a room with no pair key', async (s) => [(await s.dial().ask({ t: 'create' })).room]],
]) {
  test(`${name}, closed during one write: none comes back`, async (t) => {
    const { file } = scratch(t);
    const s = await start();
    const codes = await rooms(s);
    s.saveState(file);
    const before = JSON.parse(readFileSync(file, 'utf8'));
    for (const code of codes) assert.equal(s.closeRoom(code), true);
    s.saveState(file);
    await s.stop();
    writeFileSync(file, JSON.stringify({ ...JSON.parse(readFileSync(file, 'utf8')), rooms: before.rooms }));
    const next = await start();
    next.loadState(file);
    for (const code of codes) assert.equal((await next.dial().ask({ t: 'join', room: code })).code, 'no_such_room');
    await next.stop();
  });
}

test('the code of a closed room is given to no other room while its mark lasts', async () => {
  const s = await start({ codeLength: 1, maxConnsPerIp: 0, maxRoomsPerIp: 0 });
  const { room } = await s.dial().ask({ t: 'create' });
  s.closeRoom(room);
  const given = [];
  for (let i = 0; i < 31; i++) given.push((await s.dial().ask({ t: 'create' })).room); // every other code there is
  assert.ok(!given.includes(room));
  await s.stop();
});

// today's marks name no room: they mean the rooms of the pair that the file holds, and no room made afterwards
test('a mark from an older state file does not reach a room made after it was read', async (t) => {
  const { file } = scratch(t);
  const s = await start();
  await meet(s.dial());
  s.saveState(file);
  await s.stop();
  const state = JSON.parse(readFileSync(file, 'utf8'));
  writeFileSync(file, JSON.stringify({ ...state, rooms: [], closed: [[state.rooms[0].pair, Date.now() + 60_000]] }));
  const next = await start();
  next.loadState(file);
  const p = await byCode(next);
  next.saveState(file);
  await next.stop();
  const third = await start();
  third.loadState(file);
  assert.equal((await third.dial().ask({ t: 'join', room: p.room, k: p.g.vk, v: 4 })).t, 'joined');
  await third.stop();
});
