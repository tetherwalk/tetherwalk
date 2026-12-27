// SPDX-License-Identifier: GPL-3.0-or-later

// What a public relay needs from the one who runs it: rooms nobody comes back to go away by themselves, one player's guessing behind a
// shared address does not keep a returning pair out, no line of the log carries what a player sent, and the operator can list the rooms
// and close one from the same machine. The Node relay only: the portal's GDScript relay serves the Local game.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { mkdtempSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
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
