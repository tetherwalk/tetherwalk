// SPDX-License-Identifier: GPL-3.0-or-later

// The voice forwarder (server/voice.mjs) behind the Node relay: tokens over the TCP line, UDP packets between the seats of a
// room. The portal's GDScript relay has no voice (the Local game has no voice), so these tests always run
// the Node relay, also under COOP_RELAY=godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import dgram from 'node:dgram';
import { createServer } from './server.mjs';
import { createVoiceForwarder, VERSION, T_AUDIO, T_HELLO, T_AUDIO_OUT, T_HELLO_ACK, OUT_HEADER } from './voice.mjs';

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

async function start(opts = {}, relayOpts = {}) {
  const voice = opts === null ? null : createVoiceForwarder(opts);
  const vport = voice ? await voice.start(0, '127.0.0.1') : 0;
  const { server } = createServer({ ...relayOpts, voice });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const port = server.address().port;
  const open = [];
  const env = {
    voice, vport, port,
    // a relay line that collects the messages it receives
    async line() {
      const s = net.connect(port, '127.0.0.1');
      await new Promise((r) => s.once('connect', r));
      s.setEncoding('utf8');
      s.msgs = [];
      let buf = '';
      s.on('data', (d) => {
        buf += d;
        let nl;
        while ((nl = buf.indexOf('\n')) >= 0) { s.msgs.push(JSON.parse(buf.slice(0, nl))); buf = buf.slice(nl + 1); }
      });
      s.on('error', () => {});
      s.say = (m) => s.write(JSON.stringify(m) + '\n');
      s.next = async (pred, ms = 30_000) => {
        const t0 = performance.now();
        for (;;) {
          const i = s.msgs.findIndex(pred);
          if (i >= 0) return s.msgs.splice(i, 1)[0];
          if (performance.now() - t0 > ms) throw new Error(`no matching message; got ${JSON.stringify(s.msgs)}`);
          await wait(5);
        }
      };
      open.push(s);
      return s;
    },
    // a UDP client that collects the datagrams it receives
    async udp() {
      const u = dgram.createSocket('udp4');
      await new Promise((r) => u.bind(0, '127.0.0.1', r));
      u.got = [];
      u.on('message', (b) => u.got.push(b));
      u.out = (type, token, seq, payload = Buffer.alloc(0)) => {
        const b = Buffer.concat([Buffer.from([VERSION, type]), Buffer.from(token, 'hex'), Buffer.from([seq >> 8, seq & 0xff]), payload]);
        u.send(b, vport, '127.0.0.1');
      };
      open.push(u);
      return u;
    },
    async stop() {
      for (const o of open) (o.destroy ? o.destroy() : o.close());
      await new Promise((r) => server.close(r));
      await voice?.stop();
    },
  };
  return env;
}

// A room with `n` seats where every seat asked for voice: [{ line, udp, token }]
async function room(env, n = 2) {
  const host = await env.line();
  host.say(n === 3 ? { t: 'create', n: 3 } : { t: 'create' });
  const { room: code } = await host.next((m) => m.t === 'joined');
  const lines = [host];
  for (let i = 1; i < n; i++) {
    const l = await env.line();
    l.say({ t: 'join', room: code });
    await l.next((m) => m.t === 'joined');
    lines.push(l);
  }
  const seats = [];
  for (const line of lines) {
    line.say({ t: 'voice' });
    const v = await line.next((m) => m.t === 'voice' && m.token);
    assert.equal(v.port, env.vport);
    const udp = await env.udp();
    udp.out(T_HELLO, v.token, 0);
    seats.push({ line, udp, token: v.token, seat: v.seat, code });
  }
  for (const s of seats) await until(() => s.udp.got.some((b) => b[1] === T_HELLO_ACK));
  return seats;
}

// generous limits, for a loaded machine: what is waited for ends the wait at once
async function until(f, ms = 30_000) {
  const t0 = performance.now();
  while (!f()) {
    if (performance.now() - t0 > ms) throw new Error('timed out');
    await wait(5);
  }
}

const audio = (u) => u.got.filter((b) => b[1] === T_AUDIO_OUT);

test('a voice packet reaches the other seat with the sender seat and sequence, payload untouched, and not the sender', async () => {
  const env = await start();
  try {
    const [a, b] = await room(env);
    const ack = a.udp.got.find((x) => x[1] === T_HELLO_ACK);
    assert.equal(ack[2], 0, 'the hello answer carries the seat');
    const payload = Buffer.from('opaque-opus-or-ciphertext');
    a.udp.out(T_AUDIO, a.token, 513, payload);
    await until(() => audio(b.udp).length === 1);
    const got = audio(b.udp)[0];
    assert.deepEqual([got[0], got[1], got[2], got.readUInt16BE(3)], [VERSION, T_AUDIO_OUT, 0, 513]);
    assert.deepEqual(got.subarray(OUT_HEADER), payload);
    assert.ok(!got.includes(Buffer.from(a.token, 'hex')), 'the sender token never leaves the forwarder');
    b.udp.out(T_AUDIO, b.token, 1, Buffer.from('x'));
    await until(() => audio(a.udp).length === 1);
    assert.equal(audio(a.udp)[0][2], 1);
    await wait(50);
    assert.equal(audio(a.udp).length, 1, 'no echo to the sender');
    assert.equal(audio(b.udp).length, 1);
  } finally { await env.stop(); }
});

test('the other seats hear who joins and leaves the voice chat', async () => {
  const env = await start();
  try {
    const host = await env.line();
    host.say({ t: 'create' });
    const { room: code } = await host.next((m) => m.t === 'joined');
    const guest = await env.line();
    guest.say({ t: 'join', room: code });
    await guest.next((m) => m.t === 'joined');
    host.say({ t: 'voice' });
    await host.next((m) => m.t === 'voice' && m.token);
    assert.deepEqual(await guest.next((m) => m.t === 'voice_peer'), { t: 'voice_peer', seat: 0, on: true });
    host.say({ t: 'voice', off: true });
    assert.deepEqual(await host.next((m) => m.t === 'voice'), { t: 'voice', off: true, why: 'off' });
    assert.deepEqual(await guest.next((m) => m.t === 'voice_peer'), { t: 'voice_peer', seat: 0, on: false });
    assert.equal(env.voice.slots(), 0);
  } finally { await env.stop(); }
});

test('unknown tokens, foreign addresses, bad headers and oversized packets are dropped without an answer', async () => {
  const env = await start({ maxPacket: 200 });
  try {
    const [a, b] = await room(env);
    const stranger = await env.udp();
    stranger.out(T_AUDIO, '00'.repeat(16), 1, Buffer.from('hi'));
    stranger.out(T_HELLO, '00'.repeat(16), 1);
    stranger.out(T_AUDIO, a.token, 1, Buffer.from('stolen token, other address'));
    stranger.send(Buffer.from([9, 9, 9]), env.vport, '127.0.0.1');
    a.udp.out(T_AUDIO, a.token, 2, Buffer.alloc(300));
    const { stats } = env.voice;
    await until(() => stats.dropUnknown + stats.dropAddr + stats.dropSize >= 5); // the forwarder has read all five
    await wait(20); // and an answer, if it sent one, is here
    assert.equal(stranger.got.length, 0, 'nothing is ever sent back to an unknown peer');
    assert.equal(audio(b.udp).length, 0);
    assert.equal(env.voice.stats.dropUnknown, 3);
    assert.equal(env.voice.stats.dropAddr, 1);
    assert.equal(env.voice.stats.dropSize, 1);
  } finally { await env.stop(); }
});

test('the rate cap holds a flood to the burst plus the refill', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() }); // the refill runs on the test's clock
  const env = await start({ pps: 50, burst: 10 });
  try {
    const [a, b] = await room(env);
    for (let i = 0; i < 200; i++) a.udp.out(T_AUDIO, a.token, i, Buffer.alloc(60));
    t.mock.timers.tick(150); // what the flood meets when it is read within 150 ms
    await until(() => audio(b.udp).length + env.voice.stats.dropRate >= 200);
    const n = audio(b.udp).length;
    // the hello took one token from the bucket; 150 ms refill = 7.5 more at 50/s
    assert.ok(n >= 9 && n <= 20, `forwarded ${n}`);
    assert.ok(env.voice.stats.dropRate >= 180, `dropped ${env.voice.stats.dropRate}`);
  } finally { await env.stop(); }
});

test('the byte cap stops large packets before the packet count does', async (t) => {
  t.mock.timers.enable({ apis: ['Date'], now: Date.now() }); // nothing refills while the machine is busy
  const env = await start({ pps: 1000, burst: 1000, bps: 2000, maxPacket: 512 });
  try {
    const [a, b] = await room(env);
    for (let i = 0; i < 20; i++) a.udp.out(T_AUDIO, a.token, i, Buffer.alloc(480));
    t.mock.timers.tick(100);
    await until(() => audio(b.udp).length + env.voice.stats.dropRate >= 20);
    const n = audio(b.udp).length;
    assert.ok(n >= 3 && n <= 5, `forwarded ${n} packets of 500 bytes under a 2000 B/s cap`);
  } finally { await env.stop(); }
});

test('voice is room-scoped: another room never hears it', async () => {
  const env = await start();
  try {
    const [a, b] = await room(env);
    const [c, d] = await room(env);
    assert.notEqual(a.code, c.code);
    a.udp.out(T_AUDIO, a.token, 1, Buffer.from('room one'));
    await until(() => audio(b.udp).length === 1);
    await wait(50);
    assert.equal(audio(c.udp).length + audio(d.udp).length, 0);
  } finally { await env.stop(); }
});

test('a trio room fans a packet out to both other seats', async () => {
  const env = await start();
  try {
    const [a, b, c] = await room(env, 3);
    b.udp.out(T_AUDIO, b.token, 7, Buffer.from('trio'));
    await until(() => audio(a.udp).length === 1 && audio(c.udp).length === 1);
    assert.equal(audio(a.udp)[0][2], 1);
    assert.equal(audio(c.udp)[0][2], 1);
    assert.equal(audio(b.udp).length, 0);
  } finally { await env.stop(); }
});

test('a seat whose relay line drops or leaves loses its token; the others are told', async () => {
  const env = await start();
  try {
    const [a, b, c] = await room(env, 3);
    a.line.destroy();
    assert.deepEqual(await b.line.next((m) => m.t === 'voice_peer' && !m.on), { t: 'voice_peer', seat: 0, on: false });
    a.udp.out(T_AUDIO, a.token, 1, Buffer.from('ghost'));
    c.line.say({ t: 'leave' });
    await b.line.next((m) => m.t === 'voice_peer' && m.seat === 2 && !m.on);
    c.udp.out(T_AUDIO, c.token, 1, Buffer.from('gone'));
    await until(() => env.voice.stats.dropUnknown >= 2);
    assert.equal(audio(b.udp).length, 0);
    assert.equal(env.voice.stats.dropUnknown, 2);
    assert.equal(env.voice.slots(), 1);
  } finally { await env.stop(); }
});

test('asking again gives a new token (a changed network) and the old one stops working', async () => {
  const env = await start();
  try {
    const [a, b] = await room(env);
    a.line.say({ t: 'voice' });
    const v = await a.line.next((m) => m.t === 'voice' && m.token);
    assert.notEqual(v.token, a.token);
    const moved = await env.udp(); // the same player behind a new address
    moved.out(T_AUDIO, v.token, 1, Buffer.from('new address'));
    a.udp.out(T_AUDIO, a.token, 2, Buffer.from('old token'));
    await until(() => audio(b.udp).length === 1);
    await wait(50);
    assert.equal(audio(b.udp).length, 1);
    assert.deepEqual(audio(b.udp)[0].subarray(OUT_HEADER), Buffer.from('new address'));
  } finally { await env.stop(); }
});

test('a player who only listens keeps the slot while the partner talks, or while the game is being played', async (t) => {
  // the forwarder's clock and sweeps are the test's: each beat is read before the time moves on
  t.mock.timers.enable({ apis: ['setInterval', 'Date'], now: Date.now() });
  const env = await start({ idleMs: 300, sweepMs: 20 });
  try {
    const [a, b] = await room(env);
    const keepalive = async () => {
      const n = a.udp.got.length;
      a.udp.out(T_HELLO, a.token, 0);
      await until(() => a.udp.got.slice(n).some((x) => x[1] === T_HELLO_ACK));
    };
    for (let ms = 0; ms < 900; ms += 50) {
      const n = audio(a.udp).length;
      await keepalive();
      b.udp.out(T_AUDIO, b.token, 1, Buffer.from('b'));
      await until(() => audio(a.udp).length > n);
      t.mock.timers.tick(50);
    }
    assert.equal(env.voice.slots(), 2, 'listening to the partner');
    for (let ms = 0; ms < 900; ms += 50) {
      await keepalive();
      a.line.say({ t: 'pos', x: 1 });
      await b.line.next((m) => m.t === 'pos');
      t.mock.timers.tick(50);
    }
    assert.equal(env.voice.slots(), 2, 'nobody talks, but they play');
  } finally { await env.stop(); }
});

test('with nobody talking nor playing for idleMs the slots are released, keepalives do not hold them, and the seats are told', async (t) => {
  t.mock.timers.enable({ apis: ['setInterval', 'Date'], now: Date.now() });
  const env = await start({ idleMs: 150, sweepMs: 20 });
  try {
    const [a, b] = await room(env);
    for (let ms = 0; ms < 600 && env.voice.slots(); ms += 30) {
      const n = a.udp.got.length;
      a.udp.out(T_HELLO, a.token, 0);
      a.line.say({ t: 'ping' });
      await until(() => a.udp.got.length > n);
      await a.line.next((m) => m.t === 'pong');
      t.mock.timers.tick(30);
    }
    for (const p of [a, b]) assert.deepEqual(await p.line.next((m) => m.t === 'voice' && m.off), { t: 'voice', off: true, why: 'idle' });
    assert.equal(env.voice.slots(), 0);
    assert.equal(env.voice.stats.released, 2);
  } finally { await env.stop(); }
});

test('beyond maxSlots a request waits in the queue and gets the first slot that frees', async () => {
  const env = await start({ maxSlots: 1 });
  try {
    const host = await env.line();
    host.say({ t: 'create' });
    const { room: code } = await host.next((m) => m.t === 'joined');
    const guest = await env.line();
    guest.say({ t: 'join', room: code });
    await guest.next((m) => m.t === 'joined');
    host.say({ t: 'voice' });
    await host.next((m) => m.t === 'voice' && m.token);
    guest.say({ t: 'voice' });
    assert.deepEqual(await guest.next((m) => m.t === 'voice'), { t: 'voice', queued: 1 });
    assert.equal(env.voice.queued(), 1);
    host.say({ t: 'voice', off: true });
    const v = await guest.next((m) => m.t === 'voice' && m.token);
    assert.equal(v.seat, 1);
    assert.equal(env.voice.queued(), 0);
    assert.equal(env.voice.slots(), 1);
  } finally { await env.stop(); }
});

test('the header follows a promoted seat: the host quits, the guest becomes seat 0 and a newcomer hears it as 0', async () => {
  const env = await start();
  try {
    const [a, b] = await room(env);
    a.line.say({ t: 'leave' });
    await b.line.next((m) => m.t === 'promoted');
    const c = await env.line();
    c.say({ t: 'join', room: a.code });
    await c.next((m) => m.t === 'joined');
    c.say({ t: 'voice' });
    const v = await c.next((m) => m.t === 'voice' && m.token);
    const cu = await env.udp();
    cu.out(T_HELLO, v.token, 0);
    await until(() => cu.got.length === 1);
    b.udp.out(T_AUDIO, b.token, 3, Buffer.from('promoted'));
    await until(() => audio(cu).length === 1);
    assert.equal(audio(cu)[0][2], 0);
  } finally { await env.stop(); }
});

test('voice needs a room, and a relay without a forwarder says so', async () => {
  const env = await start(null);
  try {
    const s = await env.line();
    s.say({ t: 'voice' });
    assert.equal((await s.next((m) => m.t === 'error')).code, 'not_in_room');
    s.say({ t: 'create' });
    await s.next((m) => m.t === 'joined');
    s.say({ t: 'voice' });
    assert.equal((await s.next((m) => m.t === 'error')).code, 'no_voice');
  } finally { await env.stop(); }
});
