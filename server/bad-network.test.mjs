// SPDX-License-Identifier: GPL-3.0-or-later

import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import dgram from 'node:dgram';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { startRelay, RELAY } from './relay-under-test.mjs';
import { createServer } from './server.mjs';
import { createVoiceForwarder } from './voice.mjs';
import { createBadNetwork, createBadUdp, Player, wait } from './bad-network.mjs';

const SEED = Number(process.env.SEED ?? 1);
const times = []; // [case, what, ms]
const measured = (t, what, ms) => { times.push([t.name, what, ms]); t.diagnostic(`${what}: ${ms} ms`); };

let relay;
let bystander;
const open = new Set(); // rooms no test has closed yet: one that fails never gets to it, and its lines would keep the run waiting

// Another room of the same relay, playing all along over a good line
async function startBystander(port) {
  const a = new Player('bystander host');
  const b = new Player('bystander guest');
  await a.create(port);
  const told = a.next((m) => m.t === 'peer_joined');
  await b.join(port, a.room);
  await told;
  const timer = setInterval(() => { a.give(); b.give(); }, 100);
  return {
    async check() {
      await delivered(a, b);
      await delivered(b, a);
      for (const p of [a, b]) assert.deepEqual(p.log.filter((m) => ['peer_left', 'closed', 'error'].includes(m.t)), [], `${p.name} noticed something`);
    },
    stop() { clearInterval(timer); a.drop(); b.drop(); },
  };
}

before(async () => {
  relay = await startRelay();
  bystander = await startBystander(relay.port);
});

after(async () => {
  for (const r of open) await r.close();
  bystander?.stop();
  await relay?.stop();
  console.log(`\nTime to be back in the room (${RELAY} relay)\n${times.map(([c, w, ms]) => `  ${String(ms).padStart(6)} ms  ${c}: ${w}`).join('\n')}`);
});

// Waits until everything `from` has sent so far is in `to`, then checks: once each, in order, none thrown away
async function delivered(from, to, ms = 30_000) {
  const n = from.sent.length;
  for (const end = Date.now() + ms; to.applied.length < n && !to.overtaken.length && Date.now() < end;) await wait(20);
  await wait(50);
  assert.deepEqual(to.overtaken, [], `${to.name} threw away deliveries that a later one had overtaken`);
  assert.deepEqual(to.applied.slice(0, n), from.sent.slice(0, n), `${from.name} -> ${to.name}`);
  assert.equal(new Set(to.applied).size, to.applied.length, `${to.name} applied one twice`);
}

/** A room whose two players reach the relay through their own bad line. */
async function room(hostLine = {}, guestLine = hostLine, port = relay.port) {
  const lines = [await createBadNetwork({ port, seed: SEED, ...hostLine }), await createBadNetwork({ port, seed: SEED + 1, ...guestLine })];
  const host = new Player('host');
  const guest = new Player('guest');
  assert.equal((await host.create(lines[0].port)).t, 'joined');
  const told = host.next((m) => m.t === 'peer_joined');
  assert.equal((await guest.join(lines[1].port, host.room)).t, 'joined');
  await told;
  const r = {
    host, guest,
    hostNet: lines[0], guestNet: lines[1],
    hostLink: () => lines[0].links.at(-1),
    guestLink: () => lines[1].links.at(-1),
    async close() { open.delete(r); host.drop(); guest.drop(); await Promise.all(lines.map((l) => l.close())); },
  };
  open.add(r);
  return r;
}

async function sendBoth(r, count, gapMs) {
  for (let i = 0; i < count; i++) { r.host.give(); r.guest.give(); await wait(gapMs); }
}

// The guest's line is reset and it comes back: the host is told both, and the time is measured
async function resetAndReturn(t, r, what = 'reset to back in the room') {
  const left = r.host.next((m) => m.t === 'peer_left', 10_000, 'peer_left');
  const back = r.host.next((m) => m.t === 'peer_joined', 20_000, 'peer_joined');
  const t0 = Date.now();
  r.guestLink().cut();
  await left;
  await r.guest.comeBack(r.guestNet.port);
  measured(t, what, Date.now() - t0);
  await back;
  assert.equal(r.guest.seat, 1);
}

for (const latency of [80, 200, 400]) {
  test(`${latency} ms each way with jitter, lines split`, async (t) => {
    const r = await room({ latencyMs: latency, jitterMs: latency / 2, split: 40, handshake: true });
    await sendBoth(r, 20, 30);
    await delivered(r.host, r.guest);
    await delivered(r.guest, r.host);
    await resetAndReturn(t, r);
    r.host.give(5);
    await delivered(r.host, r.guest);
    await bystander.check();
    await r.close();
  });
}

test('stalls: nothing for 0.2 to 3 s, then all of it', async (t) => {
  const r = await room({ latencyMs: 20, stalls: { every: [100, 300], for: [200, 800] } });
  await sendBoth(r, 30, 40);
  r.hostLink().stall(3000);
  const t0 = Date.now();
  await sendBoth(r, 5, 20);
  await delivered(r.host, r.guest);
  await delivered(r.guest, r.host);
  t.diagnostic(`the 3 s stall held the deliveries ${Date.now() - t0} ms; nobody was dropped`);
  assert.equal(r.host.log.filter((m) => m.t === 'peer_left').length, 0);
  await bystander.check();
  await r.close();
});

test('lines split at any byte, both ways', async () => {
  const r = await room({ split: 3 });
  await sendBoth(r, 15, 5);
  r.guest.confirm();
  await delivered(r.host, r.guest);
  await delivered(r.guest, r.host);
  await bystander.check();
  await r.close();
});

test('a line of 3 KB/s', async (t) => {
  const r = await room({ bytesPerS: 3000 });
  const t0 = Date.now();
  r.host.give(60);
  r.guest.give(60);
  await delivered(r.host, r.guest);
  await delivered(r.guest, r.host);
  t.diagnostic(`60 deliveries each way in ${Date.now() - t0} ms`);
  await bystander.check();
  await r.close();
});

test('a reset in the middle of a delivery, before its confirmation', async (t) => {
  const r = await room({ latencyMs: 40 });
  r.guestLink().cutToPlayer('"i":6,');
  const left = r.host.next((m) => m.t === 'peer_left');
  const t0 = Date.now();
  r.host.give(10);
  await left;
  assert.deepEqual(r.guest.applied, [1, 2, 3, 4, 5], 'the sixth was cut in half');
  await r.guest.comeBack(r.guestNet.port);
  measured(t, 'cut mid-delivery to back in the room', Date.now() - t0);
  await delivered(r.host, r.guest);
  await bystander.check();
  await r.close();
});

test('a reset around the confirmation: cut in the middle of it, and right after it', async (t) => {
  const r = await room({ latencyMs: 40 });
  r.host.give(5);
  await delivered(r.host, r.guest);
  r.guestLink().cutToRelay('"t":"sd"'); // the confirmation never arrives: the relay still holds the five
  const left = r.host.next((m) => m.t === 'peer_left');
  r.guest.confirm();
  await left;
  await r.guest.comeBack(r.guestNet.port);
  await wait(300);
  await delivered(r.host, r.guest); // nothing applied again
  r.host.give(5);
  await delivered(r.host, r.guest);
  r.guest.confirm();
  await wait(200); // it has reached the relay
  await resetAndReturn(t, r, 'reset after a confirmation to back');
  const from = r.guest.log.length;
  await wait(300);
  assert.equal(r.guest.log.slice(from).filter((m) => m.t === 'gf').length, 0, 'confirmed deliveries came again');
  await delivered(r.host, r.guest);
  await bystander.check();
  await r.close();
});

test('both players reset at the same time, with deliveries on the way', async (t) => {
  const r = await room({ latencyMs: 200 });
  r.host.give(8);
  r.guest.give(8);
  await wait(300); // the relay has them, neither player does
  const t0 = Date.now();
  r.hostLink().cut();
  r.guestLink().cut();
  assert.equal(r.host.applied.length + r.guest.applied.length, 0);
  await wait(50);
  await Promise.all([r.host.comeBack(r.hostNet.port), r.guest.comeBack(r.guestNet.port)]);
  measured(t, 'both reset to both back', Date.now() - t0);
  assert.deepEqual([r.host.seat, r.guest.seat], [0, 1]);
  await delivered(r.host, r.guest);
  await delivered(r.guest, r.host);
  await bystander.check();
  await r.close();
});

test('ten resets in a row, deliveries sent while away', async (t) => {
  const r = await room({ latencyMs: 30, jitterMs: 20 });
  let slowest = 0;
  for (let i = 0; i < 10; i++) {
    const left = r.host.next((m) => m.t === 'peer_left');
    const back = r.host.next((m) => m.t === 'peer_joined');
    r.guestLink().cut();
    await left;
    r.host.give(3);
    await wait(100); // they are queued at the relay
    slowest = Math.max(slowest, await r.guest.comeBack(r.guestNet.port));
    await back;
    if (i % 2) await delivered(r.host, r.guest); // every other time the next reset falls on the resend
  }
  measured(t, 'slowest of ten returns', slowest);
  await delivered(r.host, r.guest);
  assert.equal(r.guest.applied.length, 30);
  await bystander.check();
  await r.close();
});

test('half-open: the seat secret takes the seat back at once, and only its owner gets it', async (t) => {
  const r = await room({ latencyMs: 50 });
  const old = r.guestLink();
  const secret = r.guest.k;
  old.halfOpen();
  r.host.give(5); // forwarded into the void
  await wait(200);
  assert.equal(r.guest.applied.length, 0);
  const stranger = new Player('stranger');
  assert.equal((await stranger.join(r.guestNet.port, r.host.room, { seat: 1, k: 'f'.repeat(24) })).code, 'no_such_room');
  assert.equal((await stranger.join(r.guestNet.port, r.host.room)).code, 'room_full');
  stranger.drop();
  const left = r.host.next((m) => m.t === 'peer_left');
  const back = r.host.next((m) => m.t === 'peer_joined');
  r.guest.drop();
  assert.equal(r.guest.k, secret);
  measured(t, 'new connection with the secret to back', await r.guest.comeBack(r.guestNet.port));
  await Promise.all([left, back]);
  assert.ok(old.relayClosedAt > 0, 'the relay closed the old connection');
  assert.equal(r.guest.seat, 1);
  await delivered(r.host, r.guest);
  await bystander.check();
  await r.close();
});

test('half-open, without the secret: the named seat yields after 4 s of silence', async (t) => {
  const r = await room({ latencyMs: 50 });
  // the 4 s count from the last thing the relay heard of the guest, which is not before this ping
  const t0 = Date.now();
  const pong = r.guest.next((m) => m.t === 'pong', 30_000, 'pong');
  r.guest.say({ t: 'ping' });
  await pong;
  r.guestLink().halfOpen();
  r.host.give(5);
  r.guest.drop();
  let m;
  let refused = 0;
  for (;;) {
    m = await r.guest.join(r.guestNet.port, r.host.room, { seat: 1 });
    if (m.t === 'joined' || Date.now() - t0 > 30_000) break;
    assert.equal(m.code, 'room_full');
    refused++;
    await wait(250);
  }
  measured(t, `silent connection to back (${refused} times room_full first)`, Date.now() - t0);
  assert.equal(m.t, 'joined');
  assert.ok(Date.now() - t0 >= 3900, 'not before 4 s of silence');
  await delivered(r.host, r.guest);
  await bystander.check();
  await r.close();
});

test('a phone changes network: another address, the same secret', async (t) => {
  const r = await room({ latencyMs: 100 }, { latencyMs: 100, from: '127.0.0.2' });
  r.host.give(3);
  await delivered(r.host, r.guest);
  const old = r.guestLink();
  old.halfOpen();
  r.guest.drop();
  r.host.give(3);
  r.guestNet.next({ latencyMs: 200, jitterMs: 60, from: '127.0.0.3', handshake: true });
  measured(t, 'new network (200 ms) to back', await r.guest.comeBack(r.guestNet.port));
  assert.ok(old.relayClosedAt > 0);
  await delivered(r.host, r.guest);
  r.guest.give(3);
  await delivered(r.guest, r.host);
  await bystander.check();
  await r.close();
});

test('a player that stops reading: it is closed and nothing is lost', async (t) => {
  const r = await room();
  r.guestLink().slowReader();
  const big = 'x'.repeat(60_000);
  let dropped = false;
  r.host.next((m) => m.t === 'peer_left', 30_000).then(() => { dropped = true; }, () => {});
  let sent = 0;
  for (; sent < 300 && !dropped; sent++) {
    r.host.say({ t: 'pm', d: big });
    if (sent % 10 === 0) r.host.give();
    await wait(3);
  }
  await wait(200);
  t.diagnostic(`${dropped ? 'closed' : 'still connected'} after ${Math.round(sent * 0.06)} MB unread`);
  if (RELAY === 'node') assert.ok(dropped, 'the slow reader is closed');
  r.guest.drop(); // what it had not read is gone with its connection
  r.guestLink().destroy();
  if (!dropped) await r.host.next((m) => m.t === 'peer_left');
  measured(t, 'back after being dropped for not reading', await r.guest.comeBack(r.guestNet.port));
  await delivered(r.host, r.guest);
  await bystander.check();
  await r.close();
});

// ---- what was once lost ----

test('deliveries sent while the other is coming back are not lost', async (t) => {
  const r = await room({ latencyMs: 100 });
  const left = r.host.next((m) => m.t === 'peer_left');
  r.guestLink().cut();
  await left;
  r.host.give(3); // queued
  const timer = setInterval(() => r.host.give(), 20); // and the partner carries on playing
  try {
    await r.guest.comeBack(r.guestNet.port);
    await wait(600);
  } finally { clearInterval(timer); }
  await wait(400);
  t.diagnostic(`${r.guest.overtaken.length} of ${r.host.sent.length} lost: ${r.guest.overtaken.slice(0, 8)}`);
  try { await delivered(r.host, r.guest); } finally { await r.close(); }
});

test('a delivery on the way up when the sender\'s line is reset is not lost', async () => {
  const r = await room({ latencyMs: 100 });
  r.hostLink().cutToRelay('"t":"gf"');
  const closed = r.host.next((m) => m.t === 'closed');
  r.host.give(1);
  await closed;
  await r.host.comeBack(r.hostNet.port);
  await wait(500);
  try { await delivered(r.host, r.guest); } finally { await r.close(); }
});

// ---- voice ----

test('voice over a bad UDP path: the forwarder adds and loses nothing; a new address needs a new token', { skip: RELAY !== 'node' && 'the Local game\'s relay has voice for that mode only' }, async (t) => {
  const voice = createVoiceForwarder({});
  await voice.start(0, '127.0.0.1');
  const { server } = createServer({ voice });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const udp = await createBadUdp({ port: voice.port, seed: SEED, loss: 0.08, dup: 0.04, reorder: 0.05, delayMs: 60, jitterMs: 40 });
  const host = new Player('host');
  const guest = new Player('guest');
  const socks = [];
  t.after(async () => {
    for (const s of socks) s.close();
    udp.close();
    host.drop();
    guest.drop();
    await new Promise((r) => server.close(r));
    await voice.stop();
  });
  await host.create(server.address().port);
  await guest.join(server.address().port, host.room);
  const speak = async (player) => {
    const answer = player.next((m) => m.t === 'voice' && m.token);
    player.say({ t: 'voice' });
    const { token } = await answer;
    const u = dgram.createSocket('udp4');
    socks.push(u);
    const got = [];
    let ack = false;
    let number = Buffer.alloc(0); // what the forwarder asks back before it sends voice here
    u.on('message', (b) => { if (b[1] === 0x82 && b.length > 5) number = Buffer.from(b.subarray(5)); else if (b[1] === 0x82) ack = true; else got.push(b.readUInt16BE(3)); });
    await new Promise((r) => u.bind(0, '127.0.0.1', r));
    const packet = (type, seq) => { const b = Buffer.alloc(100); b[0] = 1; b[1] = type; b.write(token, 2, 'hex'); b.writeUInt16BE(seq, 18); return b; };
    for (let i = 0; !ack && i < 120; i++) { u.send(Buffer.concat([packet(2, 0).subarray(0, 20), number]), udp.port, '127.0.0.1'); await wait(250); } // the hello may be lost too
    assert.ok(ack, 'hello answered');
    return { u, got, packet, token };
  };
  const a = await speak(host);
  const b = await speak(guest);
  await wait(300);
  const s0 = { ...udp.stats };
  const rx0 = voice.stats.dropRate;
  for (let i = 1; i <= 150; i++) { a.u.send(a.packet(1, i), udp.port, '127.0.0.1'); await wait(20); }
  const d = (k) => udp.stats[k] - s0[k];
  const expected = () => 150 - d('lostUp') + d('dupUp') - d('lostDown') + d('dupDown');
  // the facts, not a time: all 150 have gone up, everything sent down has been sent, and what survived is in
  for (const end = Date.now() + 30_000; Date.now() < end && !(d('up') >= 150 && d('down') >= 150 - d('lostUp') + d('dupUp') && b.got.length >= expected());) await wait(20);
  await wait(500); // and nothing more than that comes
  const late = b.got.filter((s, i) => i && s < b.got[i - 1]).length;
  t.diagnostic(`sent 150, lost on the way up ${d('lostUp')} and down ${d('lostDown')}, doubled ${d('dupUp')}+${d('dupDown')}, out of order ${late}, heard ${new Set(b.got).size}`);
  assert.equal(voice.stats.dropRate, rx0);
  assert.equal(b.got.length, expected());
  // the same token from another port is not taken: the client asks again
  const moved = dgram.createSocket('udp4');
  socks.push(moved);
  await new Promise((r) => moved.bind(0, '127.0.0.1', r));
  const drops = voice.stats.dropAddr;
  moved.send(a.packet(1, 999), voice.port, '127.0.0.1');
  for (let i = 0; i < 3000 && voice.stats.dropAddr === drops; i++) await wait(10);
  assert.equal(voice.stats.dropAddr, drops + 1);
  const t0 = Date.now();
  const again = await speak(host);
  measured(t, 'new voice token and hello on the new address', Date.now() - t0);
  assert.notEqual(again.token, a.token);
});

// long-run.mjs runs for hours with nobody watching: a voice pair that is lost must be said at once and end the run red
for (const [how, says] of [['closed', /^FAILURE: voice pair 0: voice 0 b was closed/m], ['silent', /^FAILURE: voice pair 0 is not heard/m]]) {
  test(`the long run ends red when a voice pair is ${how}`, async () => {
    const env = { ...process.env, BREAK_VOICE: how, SILENT_S: '2', MINUTES: '0.12', ROOMS: '1', VOICE_PAIRS: '2', REPORT_S: '60' };
    const run = spawn(process.execPath, [fileURLToPath(new URL('./long-run.mjs', import.meta.url))], { env });
    let out = '';
    run.stdout.on('data', (d) => { out += d; });
    const [code] = await once(run, 'close');
    assert.match(out, says);
    assert.doesNotMatch(out, /voice pair 1/);
    assert.equal(code, 1, out);
  });
}
