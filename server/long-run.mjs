// SPDX-License-Identifier: GPL-3.0-or-later

// Hours of play over bad connections: rooms that live long, players reset, half-open or gone for a while and back, a few voice
// pairs, and one report a minute. The relay runs in its own process on loopback.
//   node server/long-run.mjs        MINUTES=60  ROOMS=12  VOICE_PAIRS=3  SEED=1  REPORT_S=60  SILENT_S=10
// Exit: 0 clean; 1 the relay lost, doubled or reordered a delivery it had taken, a player could not get back, or a voice pair was
// closed or not heard for SILENT_S seconds; 2 the only losses are deliveries the relay never answered `ga`, although their sender
// keeps sending them until it does. `held up` is the longest time in the minute that the relay's process and this one (the players and
// their bad lines) did not get to run: a player's failure in a minute where this one was held up for seconds says nothing of the relay.
// BREAK_VOICE=closed or silent spoils the first voice pair after 2 s, to see that the run ends red.
import dgram from 'node:dgram';
import { monitorEventLoopDelay } from 'node:perf_hooks';
import { fork } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createBadNetwork, createBadUdp, Player, random, wait } from './bad-network.mjs';

const MINUTES = Number(process.env.MINUTES ?? 60);
const ROOMS = Number(process.env.ROOMS ?? 12);
const VOICE_PAIRS = Number(process.env.VOICE_PAIRS ?? 3);
const SEED = Number(process.env.SEED ?? 1);
const REPORT_S = Number(process.env.REPORT_S ?? 60);
const SILENT_S = Number(process.env.SILENT_S ?? 10);
const BREAK_VOICE = process.env.BREAK_VOICE ?? '';
const held = monitorEventLoopDelay({ resolution: 20 });
held.enable();
// the longest hold-up of this process since the last call, in ms
const heldUp = () => { const ms = Math.round(held.max / 1e6); held.reset(); return ms; };

if (process.argv[2] === '--relay') await relayProcess();
else await main();

async function relayProcess() {
  const { createServer } = await import('./server.mjs');
  const { createVoiceForwarder } = await import('./voice.mjs');
  const voice = createVoiceForwarder({});
  await voice.start(0, '127.0.0.1');
  const relay = createServer({ voice, statsMs: 0 });
  relay.server.listen(0, '127.0.0.1', () => process.send({ port: relay.server.address().port, voicePort: voice.port }));
  process.on('message', () => {
    const loop = heldUp(); // before the collections asked for here
    global.gc(); global.gc();
    const m = process.memoryUsage();
    process.send({ rss: m.rss, heap: m.heapUsed, shed: voice.stats.dropRate, loop, ...relay.kept() });
    held.reset();
  });
  process.on('disconnect', () => process.exit(0));
}

async function main() {
  const relay = fork(fileURLToPath(import.meta.url), ['--relay'], { execArgv: ['--expose-gc'] });
  const answer = () => new Promise((ok) => { relay.once('message', ok); });
  const { port, voicePort } = await answer();
  const t0 = Date.now();
  const end = t0 + MINUTES * 60_000;
  let stop = false;
  const total = { returns: 0, slowest: 0, faults: 0, failures: [] };
  const fail = (why) => { total.failures.push(why); console.log(`FAILURE: ${why}`); };
  const rooms = [];
  const proxies = [];

  const proxy = async (seed, rnd) => {
    const latencyMs = [40, 80, 200, 400][Math.floor(rnd() * 4)];
    const p = await createBadNetwork({ port, seed, latencyMs, jitterMs: latencyMs / 2, split: rnd() < 0.3 ? 20 : 0, handshake: true,
      stalls: { every: [5000, 30_000], for: [200, 3000] } });
    proxies.push(p);
    return p;
  };

  async function makeRoom(n) {
    const rnd = random(SEED * 7919 + n);
    const seats = [];
    for (let i = 0; i < 2; i++) {
      const player = new Player(`room ${n} seat ${i}`);
      seats.push({ player, net: await proxy(SEED * 100 + n * 2 + i, rnd), away: false });
    }
    const [host, guest] = seats;
    await host.player.create(host.net.port);
    const m = await guest.player.join(guest.net.port, host.player.room);
    if (m.t !== 'joined') throw new Error(`room ${n}: ${JSON.stringify(m)}`);
    return { n, rnd, seats };
  }

  // One player's line goes wrong and the player comes back with the seat secret
  async function fault(room, seat, kind) {
    const { rnd } = room;
    seat.away = true;
    total.faults++;
    const link = seat.net.links.at(-1);
    if (kind === 'half-open') { link.halfOpen(); await wait(500 + rnd() * 3000); seat.player.drop(); }
    else if (kind === 'away') { seat.player.drop(); await wait(2000 + rnd() * 8000); }
    else { link.cut(); await wait(rnd() * 500); }
    try {
      const ms = await seat.player.comeBack(seat.net.port);
      total.returns++;
      total.slowest = Math.max(total.slowest, ms);
      if (seat.player.seat !== room.seats.indexOf(seat)) fail(`${seat.player.name} came back to seat ${seat.player.seat}`);
    } catch (e) { fail(e.message); }
    seat.away = false;
  }

  async function play(room) {
    const { rnd, seats } = room;
    let nextFault = Date.now() + 3000 + rnd() * 10_000;
    let nextSave = Date.now() + 2000 + rnd() * 8000;
    const faults = new Set();
    while (!stop) {
      await wait(100 + rnd() * 400);
      const seat = seats[Math.floor(rnd() * 2)];
      // a game only gives something for both while the two are in; what is already on its way takes its chances
      if (!seats.some((s) => s.away) && seat.player.sock) seat.player.give();
      if (Date.now() > nextSave) { for (const s of seats) if (!s.away) s.player.confirm(); nextSave = Date.now() + 5000 + rnd() * 10_000; }
      if (Date.now() > nextFault) {
        const kind = ['reset', 'half-open', 'away'][Math.floor(rnd() * 3)];
        const who = rnd() < 0.15 ? seats : [seats[Math.floor(rnd() * 2)]]; // now and then both at once
        for (const s of who) if (!s.away) { const f = fault(room, s, kind).finally(() => faults.delete(f)); faults.add(f); }
        nextFault = Date.now() + 8000 + rnd() * 15_000;
      }
      // a connection the other side lost without a fault of ours (the relay closed it) comes back too
      for (const s of seats) if (!s.away && !s.player.sock) { const f = fault(room, s, 'reset').finally(() => faults.delete(f)); faults.add(f); }
    }
    await Promise.all(faults);
  }

  // ---- voice: direct TCP, UDP through a bad path, one talker a pair ----
  const voices = [];
  async function voicePair(n) {
    const udp = await createBadUdp({ port: voicePort, seed: SEED * 31 + n, loss: 0.03, dup: 0.02, reorder: 0.03, delayMs: 80, jitterMs: 40 });
    const players = [new Player(`voice ${n} a`), new Player(`voice ${n} b`)];
    await players[0].create(port);
    await players[1].join(port, players[0].room);
    const ends = [];
    for (const p of players) {
      const asked = p.next((m) => m.t === 'voice' && m.token);
      p.say({ t: 'voice' });
      const { token } = await asked;
      const u = dgram.createSocket('udp4');
      const e = { u, got: 0, ack: false, number: Buffer.alloc(0), packet: (type, seq) => { const b = Buffer.alloc(100); b[0] = 1; b[1] = type; b.write(token, 2, 'hex'); b.writeUInt16BE(seq & 0xffff, 18); return b; } };
      u.on('message', (b) => { if (b[1] !== 0x82) e.got++; else if (b.length > 5) e.number = Buffer.from(b.subarray(5)); else e.ack = true; });
      const hello = () => Buffer.concat([e.packet(2, 0).subarray(0, 20), e.number]);
      await new Promise((r) => u.bind(0, '127.0.0.1', r));
      for (let i = 0; !e.ack && i < 20; i++) { u.send(hello(), udp.port, '127.0.0.1'); await wait(300); }
      ends.push(e);
    }
    const v = { udp, players, ends, sent: 0, base: { ...udp.stats } };
    v.beat = setInterval(() => players.forEach((p) => p.say({ t: 'ping' })), 20_000); // as the game does: a silent line is closed after 2 min
    let due = Date.now();
    v.timer = setInterval(() => {
      for (; due <= Date.now(); due += 20) ends[0].u.send(ends[0].packet(1, v.sent++), udp.port, '127.0.0.1');
    }, 10);
    voices.push(v);
    // closed: the relay put the room away, dropped a line or took a seat out of the voice chat. Said once, when it happens
    const name = `voice pair ${n}`;
    for (const p of players) {
      p.waiting.add({ test: (m) => m.t === 'closed' || m.t === 'error' || (m.t === 'voice' && m.off),
        ok: (m) => { if (!v.over) fail(`${name}: ${p.name} was closed: ${JSON.stringify(m)}`); } });
    }
    // not heard: SILENT_S turns of a second in a row in which the talker sent and nothing arrived. Turns, not time: a process that
    // was held up counts one
    let last = { sent: v.sent, got: ends[1].got };
    let silent = 0;
    v.watch = setInterval(() => {
      const heard = ends[1].got > last.got;
      if (heard && silent >= SILENT_S) console.log(`${name} is heard again`);
      if (heard) silent = 0;
      else if (v.sent > last.sent && ++silent === SILENT_S) fail(`${name} is not heard: nothing for ${SILENT_S} s, ${last.got} packets before`);
      last = { sent: v.sent, got: ends[1].got };
    }, 1000);
    if (n === 0 && BREAK_VOICE) {
      setTimeout(() => {
        if (BREAK_VOICE === 'closed') players[1].say({ t: 'voice', off: true });
        else ends[0].packet = () => Buffer.from([0]); // sent, and the forwarder drops it
      }, 2000);
    }
  }
  // what left the talker, what the bad path took and added, and what was heard. A talker that stalled (a busy machine) sends what it owes
  // at once, and the forwarder's rate cap sheds what passes its burst. What is left over is on its way: 50 packets/s a pair, 0.1 to 0.2 s
  const voiceTotals = () => voices.reduce((a, v) => {
    const d = (k) => v.udp.stats[k] - v.base[k];
    a.sent += v.sent;
    a.heard += v.ends[1].got;
    a.expected += v.sent - d('lostUp') + d('dupUp') - d('lostDown') + d('dupDown');
    return a;
  }, { sent: 0, heard: 0, expected: 0 });

  // ---- deliveries ----
  const accepted = new Map(); // delivery key -> when it was first seen as taken but not arrived
  function count(final) {
    const c = { sent: 0, got: 0, lost: 0, overtaken: 0, doubled: 0, reordered: 0, uplink: 0 };
    for (const room of rooms) {
      for (let i = 0; i < 2; i++) {
        const from = room.seats[i].player;
        const to = room.seats[1 - i].player;
        const got = new Set(to.applied);
        const over = new Set(to.overtaken);
        c.sent += from.sent.length;
        c.got += got.size;
        c.doubled += to.applied.length - got.size;
        c.reordered += to.applied.filter((v, j) => j && v < to.applied[j - 1]).length;
        for (const n of from.sent) {
          if (got.has(n)) continue;
          if (over.has(n)) { c.overtaken++; continue; }
          if (!from.accepted.has(n)) { if (final) c.uplink++; continue; }
          // taken by the relay and not there yet: lost only if it stays so for 30 s, or at the end
          const key = `${room.n}:${i}:${n}`;
          if (!accepted.has(key)) accepted.set(key, Date.now());
          if (final || Date.now() - accepted.get(key) > 30_000) c.lost++;
        }
      }
    }
    return c;
  }

  async function report(label, final = false) {
    const a = answer();
    relay.send('usage');
    const u = await a;
    const c = count(final);
    const v = voiceTotals();
    console.log(`${label}  rss ${Math.round(u.rss / 1048576)} MB heap ${(u.heap / 1048576).toFixed(1)} MB  rooms ${u.rooms}  queued ${u.queued}  sockets ${u.sockets}  ` +
      `deliveries sent ${c.sent} received ${c.got}  lost ${c.lost}  overtaken ${c.overtaken}  doubled ${c.doubled}  reordered ${c.reordered}` +
      `${final ? `  cut on the way up ${c.uplink}` : ''}  faults ${total.faults} returns ${total.returns} slowest ${total.slowest} ms  ` +
      `voice sent ${v.sent} heard ${v.heard} shed by the rate cap ${u.shed} unexplained ${v.expected - v.heard - u.shed}  held up relay ${u.loop} ms players ${heldUp()} ms`);
    return c;
  }

  console.log(`long run: ${MINUTES} min, ${ROOMS} rooms, ${VOICE_PAIRS} voice pairs, seed ${SEED}, node ${process.version}`);
  for (let n = 0; n < ROOMS; n++) rooms.push(await makeRoom(n));
  for (let n = 0; n < VOICE_PAIRS; n++) await voicePair(n);
  const playing = rooms.map((r) => play(r).catch((e) => fail(e.message)));
  let minute = 0;
  const timer = setInterval(() => { report(`[${++minute} x ${REPORT_S} s]`); }, REPORT_S * 1000);
  process.once('SIGINT', () => { stop = true; });
  while (!stop && Date.now() < end) await wait(500);
  stop = true;
  clearInterval(timer);
  await Promise.all(playing);
  for (const v of voices) { v.over = true; clearInterval(v.timer); clearInterval(v.beat); clearInterval(v.watch); }
  // the lines are good again from here: every player asks once more for what waits for it, and the queues drain
  for (const room of rooms) {
    for (const seat of room.seats) {
      try { await seat.player.comeBack(port); } catch (e) { fail(e.message); }
    }
  }
  await wait(3000);
  const c = await report('[end]', true);
  const lostByRelay = c.lost + c.overtaken + c.doubled + c.reordered;
  const code = lostByRelay || total.failures.length ? 1 : c.uplink ? 2 : 0;
  console.log(code === 0 ? 'clean' : code === 1 ? `FAILED: ${lostByRelay} deliveries lost, doubled or reordered by the relay, ${total.failures.length} failures of players or voice pairs, ${c.uplink} cut on the way up`
    : `FAILED (protocol, not the relay): ${c.uplink} deliveries cut on the way up never arrived`);
  for (const v of voices) { v.udp.close(); for (const e of v.ends) e.u.close(); for (const p of v.players) p.drop(); }
  for (const r of rooms) for (const s of r.seats) s.player.drop();
  await Promise.all(proxies.map((p) => p.close()));
  relay.kill();
  process.exitCode = code;
}
