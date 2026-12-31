// SPDX-License-Identifier: GPL-3.0-or-later

// Tests of the bench speed tools: harness/affected.mjs (which scenarios a change affects), harness/lib/benchlock.mjs (the lock with slots) and Duo.settle (the relay drained between chunks).
import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, rmSync, existsSync, writeFileSync, utimesSync, readdirSync, chmodSync, copyFileSync } from 'node:fs';
import { spawn, spawnSync } from 'node:child_process';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

const tmp = mkdtempSync(join(tmpdir(), 'benchlock-'));
process.env.COOP_BENCH_LOCK = join(tmp, 'bench.lock');
process.env.COOP_BENCH_SLOTS = '3';
const { acquireSlots, LOCK_DIR, slotIsStale, reclaimStale, isAlive, killTree, processStart } = await import('../harness/lib/benchlock.mjs');
const { affected, buildMap, EVERYTHING } = await import('../harness/affected.mjs');
import { readFileSync } from 'node:fs';

test('benchlock: slotted runs share the lock directory, the last one out removes it', async () => {
  const a = await acquireSlots(2, { poll: 10 });
  const b = await acquireSlots(1, { poll: 10 });
  assert.ok(existsSync(LOCK_DIR));
  // a legacy taker (mkdir) is excluded while any slot is held
  assert.throws(() => mkdirSync(LOCK_DIR));
  a();
  assert.ok(existsSync(LOCK_DIR), 'b still holds a slot');
  b();
  assert.ok(!existsSync(LOCK_DIR));
});

test('benchlock: a legacy holder excludes every slot, and slots are all or nothing', async () => {
  mkdirSync(LOCK_DIR);
  let got = false;
  const w = acquireSlots(1, { poll: 10 }).then((r) => { got = true; return r; });
  await new Promise((r) => setTimeout(r, 80));
  assert.equal(got, false, 'the legacy lock is held');
  rmSync(LOCK_DIR, { recursive: true });
  const rel = await w;
  assert.equal(got, true);
  // 3 slots in total: a second run that wants 3 waits for the first (which holds 1) and then takes all of them
  let got3 = false;
  const w3 = acquireSlots(3, { poll: 10 }).then((r) => { got3 = true; return r; });
  await new Promise((r) => setTimeout(r, 80));
  assert.equal(got3, false);
  rel();
  const rel3 = await w3;
  rel3();
  assert.ok(!existsSync(LOCK_DIR));
  await assert.rejects(acquireSlots(4), /3 slots/);
});

// what cannot become the lock is said at once; only a folder that is already there is waited on
const LIB = new URL('../harness/lib/benchlock.mjs', import.meta.url);
const takeOnce = (lib, env) => spawnSync(process.execPath, ['--input-type=module', '-e',
  `const { acquireSlots } = await import(${JSON.stringify(lib)}); (await acquireSlots(1, { poll: 10 }))();`],
  { env, timeout: 20000, encoding: 'utf8' });
const refused = (dir, why) => {
  const r = takeOnce(LIB.href, { ...process.env, COOP_BENCH_LOCK: dir });
  assert.equal(r.signal, null, `${why}: it waited until it was stopped`);
  assert.notEqual(r.status, 0, why);
  assert.match(r.stderr, /bench lock: /, why);
};

test('benchlock: a lock that is a file, or has no parent folder, is refused and never waited on', () => {
  writeFileSync(join(tmp, 'a-file'), '');
  refused(join(tmp, 'a-file'), 'the lock is a file');
  refused(join(tmp, 'a-file', 'bench.lock'), 'the parent is a file');
  refused(join(tmp, 'typo', 'bench.lock'), 'a mistyped COOP_BENCH_LOCK');
  assert.ok(!existsSync(join(tmp, 'typo')), 'nothing is made for a named lock');
});

test('benchlock: a read-only lock is refused and never waited on', { skip: process.platform === 'win32' || process.getuid?.() === 0 }, () => {
  const lock = join(tmp, 'sealed', 'bench.lock');
  mkdirSync(join(lock, 'slots'), { recursive: true });
  for (const [dir, why] of [[join(lock, 'slots'), 'read-only slots'], [lock, 'a read-only lock folder']]) {
    chmodSync(dir, 0o500);
    try { refused(lock, why); } finally { chmodSync(dir, 0o700); }
  }
  rmSync(join(lock, 'slots'), { recursive: true });
  chmodSync(join(tmp, 'sealed'), 0o500);
  try { refused(join(tmp, 'sealed', 'other.lock'), 'a read-only parent'); } finally { chmodSync(join(tmp, 'sealed'), 0o700); }
});

test('benchlock: the default lock makes its missing parent (a plain export has no .claude)', () => {
  const root = join(tmp, 'export');
  mkdirSync(join(root, 'harness', 'lib'), { recursive: true });
  copyFileSync(LIB, join(root, 'harness', 'lib', 'benchlock.mjs'));
  const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => k !== 'COOP_BENCH_LOCK' && !k.startsWith('GIT_')));
  const r = takeOnce(pathToFileURL(join(root, 'harness', 'lib', 'benchlock.mjs')).href, { ...env, GIT_CEILING_DIRECTORIES: tmp });
  assert.equal(r.status, 0, r.stderr);
  assert.ok(existsSync(join(root, '.claude')));
});

const deadPid = () => { const r = spawnSync(process.execPath, ['-e', 'process.stdout.write(String(process.pid))']); return Number(r.stdout.toString()); };
const slotAt = (k, owner, ageMs = 0) => {
  const d = join(LOCK_DIR, 'slots', String(k));
  mkdirSync(d, { recursive: true });
  if (owner != null) writeFileSync(join(d, 'owner'), owner);
  const t = new Date(Date.now() - ageMs);
  utimesSync(d, t, t);
  return d;
};

test('benchlock: slotIsStale proves staleness only by a dead owner, a reused PID, or an old folder without an owner', () => {
  const d = join(tmp, 'rule');
  mkdirSync(d);
  const now = Date.now();
  const opts = (o) => ({ now, orphanMs: 300000, ...o });
  writeFileSync(join(d, 'owner'), '4242 1000000');
  assert.equal(slotIsStale(d, opts({ alive: () => false })), true, 'dead owner');
  assert.equal(slotIsStale(d, opts({ alive: () => true, start: () => 1000000 })), false, 'live owner, same start');
  assert.equal(slotIsStale(d, opts({ alive: () => true, start: () => 1000000 + 4000 })), false, 'a start within the clock noise');
  assert.equal(slotIsStale(d, opts({ alive: () => true, start: () => 9000000 })), true, 'the PID now belongs to another process');
  assert.equal(slotIsStale(d, opts({ alive: () => true, start: () => null })), false, 'cannot tell: keep it');
  writeFileSync(join(d, 'owner'), 'garbage');
  assert.equal(slotIsStale(d, opts({ now })), false, 'an unreadable owner file in a young folder is kept');
  assert.equal(slotIsStale(d, opts({ now: now + 600000 })), true, 'and reclaimed once the folder is old');
  rmSync(join(d, 'owner'));
  assert.equal(slotIsStale(d, opts({ now })), false, 'no owner file, young: the owner may be writing it');
  assert.equal(slotIsStale(d, opts({ now: now + 600000 })), true, 'no owner file, old: a leak');
  assert.equal(slotIsStale(join(tmp, 'nothing'), opts()), false);
});

test('benchlock: a waiter reclaims the slots of dead runs, and keeps the slot of a live one', async () => {
  rmSync(LOCK_DIR, { recursive: true, force: true });
  const dead = deadPid();
  assert.equal(isAlive(dead), false);
  slotAt(1, `${dead} 1`);
  slotAt(2, `${process.pid} ${processStart(process.pid)}`); // this very process: alive
  slotAt(3, null, 3600000);
  const rel = await acquireSlots(2, { poll: 10 });
  const left = readdirSync(join(LOCK_DIR, 'slots')).sort();
  assert.deepEqual(left, ['1', '2', '3'], 'the dead owner and the old leak were reclaimed and retaken; the live slot stayed');
  assert.match(String(readdirSync(join(LOCK_DIR, 'slots', '2'))), /owner/);
  rel();
  assert.ok(existsSync(LOCK_DIR), 'the live slot still holds the lock');
  assert.equal(reclaimStale(join(LOCK_DIR, 'slots')), 0, 'a live owner is never reclaimed');
  rmSync(LOCK_DIR, { recursive: true });
});

test('benchlock: a young slot without an owner file waits, a legacy empty lock is never touched', async () => {
  rmSync(LOCK_DIR, { recursive: true, force: true });
  slotAt(1, null, 1000);
  slotAt(2, null, 1000);
  slotAt(3, null, 1000);
  let got = false;
  const w = acquireSlots(1, { poll: 10 }).then((r) => { got = true; return r; });
  await new Promise((r) => setTimeout(r, 120));
  assert.equal(got, false, 'a slot that may still be getting its owner file is not taken');
  for (const k of [1, 2, 3]) rmSync(join(LOCK_DIR, 'slots', String(k)), { recursive: true });
  (await w)();
  rmSync(LOCK_DIR, { recursive: true, force: true });
  mkdirSync(LOCK_DIR); // the plain mkdir lock of a worker: no slots folder
  let got2 = false;
  const w2 = acquireSlots(1, { poll: 10 }).then((r) => { got2 = true; return r; });
  await new Promise((r) => setTimeout(r, 120));
  assert.equal(got2, false);
  assert.ok(existsSync(LOCK_DIR), 'still there');
  rmSync(LOCK_DIR, { recursive: true });
  (await w2)();
});

test('benchlock: killTree stops a child and its own child, and nothing else', async () => {
  const code = "const {spawn}=require('node:child_process');const g=spawn(process.execPath,['-e','setInterval(()=>{},1000)'],{stdio:'ignore',windowsHide:true});process.stdout.write(String(g.pid)+' ');setInterval(()=>{},1000)";
  const p = spawn(process.execPath, ['-e', code], { stdio: ['ignore', 'pipe', 'ignore'], windowsHide: true });
  const gpid = await new Promise((res) => p.stdout.once('data', (d) => res(Number(String(d).trim()))));
  assert.ok(isAlive(p.pid) && isAlive(gpid));
  killTree(p.pid);
  await new Promise((r) => setTimeout(r, 600));
  assert.equal(isAlive(p.pid), false, 'the child');
  assert.equal(isAlive(gpid), false, 'its child');
  assert.equal(isAlive(process.pid), true, 'this process');
});

const map = JSON.parse(readFileSync(new URL('../harness/affected-map.json', import.meta.url), 'utf8'));

test('affected: the committed map is the one the sources generate', () => {
  assert.deepEqual(buildMap(), map);
});

test('affected: the stub and the Lua core run everything; docs and tools run nothing', () => {
  const names = Object.keys(map.scenarios);
  assert.deepEqual(affected(['patches/coop.c'], map).list, names);
  assert.deepEqual(affected(['lua/lib/coop.lua'], map).list, names);
  assert.deepEqual(affected(['lua/data/stub.lua'], map).list, names);
  assert.deepEqual(affected(['docs/settings.md', 'tools/story-scan.mjs', 'lua/test/coop_test.lua', 'harness/story-sweep.mjs'], map).list, []);
});

test('affected: a module or a scenario file runs only what mentions it; an unknown file in a bench area runs everything', () => {
  const t = affected(['lua/lib/trade.lua'], map);
  assert.ok(!t.all && t.list.includes('pair-trade') && t.list.length < Object.keys(map.scenarios).length);
  const own = affected(['harness/scenarios/starters-in-parallel.mjs'], map).list;
  assert.ok(own.includes('starters-in-parallel'));
  assert.equal(affected(['lua/lib/brand_new_module.lua'], map).list.length > 0, true);
  assert.equal(affected(['harness/lib/brand_new.mjs'], map).all, true);
  assert.ok(EVERYTHING.length > 0);
});

process.on('exit', () => rmSync(tmp, { recursive: true, force: true }));

// ---- Duo.settle: between two chunks the relay is drained until idle, not slept on
const net = await import('node:net');
const { createServer } = await import('../server/server.mjs');
const { NetSim, netConfig } = await import('../harness/lib/netsim.mjs');
const { Duo } = await import('../harness/lib/duo.mjs');

// A room relay, a NetSim in front of it and two raw clients standing in for the games (their `frame` is the network's clock)
// queue: NetSim's settle mode as Duo.start sets it: every socket event waits for Duo.settle's release()
async function relayPair(cfg = null, { queue = false } = {}) {
  const srv = createServer();
  await new Promise((r) => srv.server.listen(0, '127.0.0.1', r));
  const d = new Duo(cfg);
  d.net = new NetSim(cfg, srv.server.address().port);
  if (queue) { d.net.queue = true; d.net.relay(srv.server); }
  const games = [];
  for (const name of ['A', 'B']) {
    const emu = { name, frame: 0 };
    const port = await d.net.portFor(emu);
    const sock = net.connect(port, '127.0.0.1');
    if (queue) sock.setNoDelay(true); // as the bench host's `nodelay` sets the games' sockets
    const g = { emu, sock, lines: [] };
    let buf = '';
    sock.setEncoding('utf8');
    sock.on('data', (s) => { buf += s; let i; while ((i = buf.indexOf('\n')) >= 0) { g.lines.push(JSON.parse(buf.slice(0, i))); buf = buf.slice(i + 1); } });
    await new Promise((r) => sock.once('connect', r));
    games.push(g);
  }
  const close = () => { for (const g of games) g.sock.destroy(); d.net.close(); srv.server.close(); srv.server.closeAllConnections?.(); };
  return { d, A: games[0], B: games[1], close };
}

test('settle: a message that crosses the relay is in the other game before settle returns, with no timer', async () => {
  const { d, A, B, close } = await relayPair();
  try {
    A.sock.write('{"t":"create"}\n');
    await d.settle();
    const room = A.lines.find((m) => m.t === 'joined')?.room;
    assert.ok(room, `A got its room: ${JSON.stringify(A.lines)}`);
    B.sock.write(`{"t":"join","room":"${room}"}\n`);
    await d.settle();
    assert.ok(B.lines.some((m) => m.t === 'joined' && m.peer), 'B is in the room with A');
    assert.ok(A.lines.some((m) => m.t === 'peer_joined'), 'A was told before settle returned');
    // a relayed message (two legs and the relay in between) in one settle
    A.sock.write('{"t":"pos","x":3}\n');
    await d.settle();
    assert.deepEqual(B.lines.at(-1), { t: 'pos', x: 3 });
    assert.equal(d.net.busy(), false);
  } finally { close(); }
});

test('settle: with a simulated network a held message waits for the frame clock, not for settle or the wall clock', async () => {
  const cfg = netConfig({ COOP_NET: '100', COOP_NET_STALL: '0' }); // 50 ms a leg: 3 frames each way
  const { d, A, B, close } = await relayPair(cfg);
  try {
    A.sock.write('{"t":"create"}\n');
    await d.settle();
    assert.equal(A.lines.length, 0, 'held on the way up: no frame ran');
    assert.equal(d.net.busy(), false, 'a chunk held for a later frame is not "busy"');
    A.emu.frame += 3; await d.settle();  // the up leg leaves; the answer is now held on the way down (A's clock: frame 3 + 3)
    assert.equal(A.lines.length, 0);
    A.emu.frame += 3; await d.settle();
    assert.equal(A.lines[0]?.t, 'joined');
  } finally { close(); }
});

test('settle: what the games write during a chunk is let in after it, A\'s before B\'s, whatever the order it arrived in', async () => {
  const { d, A, B, close } = await relayPair();
  try {
    A.sock.write('{"t":"create"}\n');
    await d.settle();
    const room = A.lines.find((m) => m.t === 'joined')?.room;
    B.sock.write(`{"t":"join","room":"${room}"}\n`);
    await d.settle();
    A.lines.length = 0; B.lines.length = 0;
    // a chunk: B writes first, then A; nothing crosses while the gate is closed
    d.net.hold();
    B.sock.write('{"t":"pos","x":2}\n');
    await new Promise((r) => setTimeout(r, 20));
    A.sock.write('{"t":"pos","x":1}\n');
    await new Promise((r) => setTimeout(r, 20));
    assert.equal(A.lines.length + B.lines.length, 0, 'held while the chunk runs');
    await d.settle();
    assert.deepEqual(B.lines, [{ t: 'pos', x: 1 }]);
    assert.deepEqual(A.lines, [{ t: 'pos', x: 2 }]);
    assert.equal(d.net.gate, false);
  } finally { close(); }
});

test('settle: a chunk held by the gate keeps the frame its game was at when the chunk began (the simulated network\'s clock)', async () => {
  const cfg = netConfig({ COOP_NET: '100', COOP_NET_STALL: '0' }); // 3 frames a leg
  const { d, A, close } = await relayPair(cfg);
  try {
    d.net.hold();
    A.sock.write('{"t":"create"}\n');
    await new Promise((r) => setTimeout(r, 20));
    A.emu.frame += 3; // the chunk ran 3 frames: the request was written at frame 0, so it leaves now (0 + 3)
    await d.settle();
    A.emu.frame += 3; await d.settle(); // and the answer 3 frames later
    assert.equal(A.lines[0]?.t, 'joined', JSON.stringify(A.lines));
  } finally { close(); }
});

test('trap: with a delay, what was already on its way still arrives; the matching chunk and what follows wait for heal', async () => {
  const cfg = netConfig({ COOP_NET: '200', COOP_NET_STALL: '0' }); // 6 frames a leg
  const { d, A, B, close } = await relayPair(cfg);
  const tick = async (n) => { for (let i = 0; i < n; i++) { A.emu.frame++; B.emu.frame++; await d.settle(); } };
  const got = () => B.lines.filter((m) => m.t === 'pos').map((m) => m.x);
  try {
    A.sock.write('{"t":"create"}\n');
    for (let i = 0; i < 40 && !A.lines.some((m) => m.t === 'joined'); i++) await tick(1);
    B.sock.write(`{"t":"join","room":"${A.lines.find((m) => m.t === 'joined')?.room}"}\n`);
    for (let i = 0; i < 40 && !A.lines.some((m) => m.t === 'peer_joined'); i++) await tick(1);
    const h = d.net.trap(A.emu, 'up', /"x":2/);
    const up = d.net.byEmu.get(A.emu).legs.find((l) => l.dir === 'up');
    // no frame passes between the two: the first is still on its way when the second is caught
    const write = async (x, n) => {
      A.sock.write(`{"t":"pos","x":${x}}\n`);
      for (let i = 0; i < 200 && up.q.length < n; i++) await new Promise((r) => setTimeout(r, 5));
      assert.equal(up.q.length, n, `message ${x} reached the simulated network`);
    };
    await write(1, 1);
    await write(2, 2);
    await tick(40);
    assert.deepEqual([h.hit, got()], [true, [1]]);
    d.net.heal(A.emu, 'up');
    await tick(20);
    assert.deepEqual(got(), [1, 2]);
  } finally { close(); }
});

// ---- NetSim queue mode: the simulated network moves on the frame clock only, whatever the kernel's timing
// One run: B joins A's room, A writes one message in `pieces` writes some milliseconds apart during a chunk, then a second one in
// one write; returns the frames B got each at and the next number of the shared generator (how many draws the run made)
async function queueRun(pieces) {
  const cfg = netConfig({ COOP_NET: '0/200', COOP_NET_STALL: '0', COOP_NET_SEED: '7' }); // every push draws 0-100 ms (0-6 frames)
  const { d, A, B, close } = await relayPair(cfg, { queue: true });
  const tick = async () => { A.emu.frame++; B.emu.frame++; await d.settle(); };
  try {
    A.sock.write('{"t":"create"}\n');
    for (let i = 0; i < 30 && !A.lines.some((m) => m.t === 'joined'); i++) await tick();
    const room = A.lines.find((m) => m.t === 'joined')?.room;
    B.sock.write(`{"t":"join","room":"${room}"}\n`);
    for (let i = 0; i < 30 && !A.lines.some((m) => m.t === 'peer_joined'); i++) await tick();
    assert.ok(A.lines.some((m) => m.t === 'peer_joined'), 'B is in A\'s room');
    const got = [];
    for (const [msg, n] of [['{"t":"pos","x":1}\n', pieces], ['{"t":"pos","x":2}\n', 1]]) {
      d.net.hold();
      const cut = Math.ceil(msg.length / n);
      for (let i = 0; i < msg.length; i += cut) { A.sock.write(msg.slice(i, i + cut)); await new Promise((r) => setTimeout(r, 5)); }
      const before = B.lines.length;
      for (let i = 0; i < 30 && B.lines.length === before; i++) await tick();
      got.push(B.emu.frame);
    }
    return { got, next: d.net.rand() };
  } finally { close(); }
}

test('queue: one message reaches the network as one push however the kernel cut it, so the run draws the same network', async () => {
  const one = await queueRun(1), three = await queueRun(3);
  assert.deepEqual(three, one, 'the same frames and the same number of draws');
});
