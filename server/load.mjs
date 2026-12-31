// SPDX-License-Identifier: GPL-3.0-or-later

// How many rooms one relay carries. The relay runs in its own process on loopback, the players in other processes, and for each size
// it prints the delay from one player to the other (p50/p95/p99), the relay's CPU and memory and what was lost or refused.
//   node server/load.mjs [rooms ...]     default: 10 100 500 1000
//   SCENARIO=game|voice|picture          game (default): each player sends the measured traffic of a real session, bursts included
//                                        voice: the same plus one talker per room (50 packets of 80 bytes a second, over UDP)
//                                        picture: trio rooms where one seat publishes battle pictures (5.4 KB, 15 a second) to one viewer
//   SECONDS=60  CLIENTS=<processes, default 6>  BREAK=1 (keep doubling until the first break)  MEM_STOP=70 (% of the machine's memory)
// Local only: it never connects to another host. Past 4000 connections raise the limit first (ulimit -n).
import net from 'node:net';
import dgram from 'node:dgram';
import { fork } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { randomBytes } from 'node:crypto';
import { monitorEventLoopDelay } from 'node:perf_hooks';
import { fileURLToPath } from 'node:url';

const SELF = fileURLToPath(import.meta.url);
const SECONDS = Number(process.env.SECONDS ?? 60);
const SCENARIO = process.env.SCENARIO ?? 'game';
const CLIENTS = Number(process.env.CLIENTS ?? 6);
const MEM_STOP = Number(process.env.MEM_STOP ?? 70);
const BREAK_P99_MS = 250;

// Messages a second and bytes of each type, one player, one direction: a recorded bench session (the bot battles back to back).
// Total 5.0 messages/s and about 270 B/s; bursts of 1,170 B/s over 10 s.
const PROFILE = [['vl', 2.121, 66], ['pk', 1.932, 30], ['pos', 0.358, 65], ['nm', 0.33, 41], ['ns', 0.264, 43], ['hi', 0.041, 159],
  ['state', 0.007, 1659], ['ps', 0.007, 1327], ['pm', 0.007, 1236], ['ru', 0.004, 2215]];
const RATE = PROFILE.reduce((n, p) => n + p[1], 0);
const BURST_S = 10;
const PERIOD_S = 60;
const BURST = 4.4; // times the average rate, BURST_S of every PERIOD_S
const BASE = (PERIOD_S - BURST * BURST_S) / (PERIOD_S - BURST_S); // so that the average stays the measured one

const now = () => Number(process.hrtime.bigint() / 1000n); // microseconds, the same clock in every process of this machine
const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

if (process.argv[2] === '--relay') await relayProcess();
else if (process.argv[2] === '--client') clientProcess();
else await main();

async function relayProcess() {
  const { createServer } = await import('./server.mjs');
  const { createVoiceForwarder } = await import('./voice.mjs');
  const voice = createVoiceForwarder({ maxSlots: 1e6 });
  const voicePort = await voice.start(0, '127.0.0.1');
  const relay = createServer({ maxRooms: 1e6, maxConns: 1e7, voice, statsMs: 0 });
  const loop = monitorEventLoopDelay({ resolution: 10 });
  loop.enable();
  relay.server.listen(0, '127.0.0.1', 8192, () => process.send({ port: relay.server.address().port, voicePort }));
  process.on('message', (m) => {
    if (m === 'reset') loop.reset();
    process.send({ rss: process.memoryUsage.rss(), cpu: process.cpuUsage(), loop: loop.percentile(99) / 1e6,
      stats: { ...relay.stats }, voice: { ...voice.stats } });
  });
}

/** A process holding the players of some rooms. */
function clientProcess() {
  const hist = new Uint32Array(100_001); // 0.1 ms bins, the last one holds everything from 10 s up
  const udpHist = new Uint32Array(100_001);
  const count = { sent: 0, got: 0, udpSent: 0, udpGot: 0, frames: 0, framesGot: 0, errors: 0, closed: 0, bytes: 0 };
  const note = (h, at) => { h[Math.min(100_000, Math.max(0, Math.round((now() - at) / 100)))]++; };
  const players = [];
  const socks = [];
  const udps = [];
  const talkers = [];
  const publishers = [];
  let running = false;

  const connect = (port, onLine) => {
    const s = net.connect(port, '127.0.0.1');
    s.setNoDelay(true);
    socks.push(s);
    let rest = '';
    s.setEncoding('latin1');
    s.on('data', (d) => {
      let text = rest + d;
      let from = 0;
      for (let end = text.indexOf('\n'); end >= 0; end = text.indexOf('\n', from)) {
        onLine(text.slice(from, end), s);
        from = end + 1;
      }
      rest = text.slice(from);
    });
    s.on('error', () => { count.errors++; });
    s.on('close', () => { if (running) count.closed++; });
    return s;
  };
  const stamp = (line) => { const i = line.indexOf('"at":'); return i < 0 ? null : Number.parseInt(line.slice(i + 5), 10); };
  const onGame = (line) => {
    const at = stamp(line);
    if (at !== null) { count.got++; note(hist, at); } else if (line.includes('"t":"error"')) count.errors++;
  };
  const seat = (port, msg) => new Promise((ok, no) => {
    const s = connect(port, (line) => {
      if (line.startsWith('{"t":"joined"')) ok({ s, joined: JSON.parse(line), onVoice: null });
      else if (line.startsWith('{"t":"voice"')) s.voice?.(JSON.parse(line));
      else if (line.startsWith('{"t":"error"')) { count.errors++; no(new Error(line)); } else onGame(line);
    });
    s.write(`${JSON.stringify(msg)}\n`);
  });

  async function room(port, voicePort) {
    const n = SCENARIO === 'picture' ? 3 : 2;
    const host = await seat(port, { t: 'create', v: 4, ...(n === 3 ? { n } : {}) });
    const members = [host];
    for (let i = 1; i < n; i++) members.push(await seat(port, { t: 'join', room: host.joined.room, v: 4 }));
    players.push(...members.map((m) => ({ ...m, credit: 0, phase: Math.random() * PERIOD_S })));
    if (SCENARIO === 'voice') {
      const mouths = [];
      for (const m of members) mouths.push(await speaker(m.s, voicePort));
      talkers.push({ mouths, t0: Math.random() * 4000 });
    }
    if (SCENARIO === 'picture') {
      const code = host.joined.room;
      const view = (who, pub) => new Promise((ok) => {
        const s = connect(port, (line) => {
          if (line.startsWith('{"t":"viewing"')) ok(s);
          else if (line.startsWith('{"t":"fr"')) { count.framesGot++; const at = stamp(line); if (at !== null) note(udpHist, at); } else if (line.includes('"error"')) count.errors++;
        });
        s.write(`${JSON.stringify({ t: 'view', room: code, seat: 0, k: who.joined.vk, ...(pub ? { pub: true } : {}) })}\n`);
      });
      await view(members[2], false);
      publishers.push(await view(host, true));
    }
  }

  function speaker(line, voicePort) {
    return new Promise((ok) => {
      line.voice = (m) => {
        if (!m.token) return;
        const u = dgram.createSocket('udp4');
        udps.push(u);
        const head = Buffer.alloc(20);
        head[0] = 1;
        head[1] = 2; // hello: binds the token to this port
        Buffer.from(m.token, 'hex').copy(head, 2);
        u.on('message', (b) => {
          if (b[1] === 0x82 && b.length > 5) return u.send(Buffer.concat([head, b.subarray(5)]), voicePort, '127.0.0.1'); // the number it asks back
          if (b[1] === 0x82) return ok({ u, token: head.subarray(2, 18), port: voicePort, seq: 0 });
          if (b[1] === 0x81 && b.length >= 13) { count.udpGot++; note(udpHist, Number(b.readBigUInt64BE(5))); }
        });
        u.bind(0, '127.0.0.1', () => u.send(head, voicePort, '127.0.0.1'));
      };
      line.write('{"t":"voice"}\n');
    });
  }

  const pick = () => {
    let x = Math.random() * RATE;
    for (const p of PROFILE) if ((x -= p[1]) <= 0) return p;
    return PROFILE[0];
  };
  const frame = randomBytes(4050).toString('base64'); // 5.4 KB, the size of a real battle picture on the wire

  function start() {
    running = true;
    let last = now();
    const t0 = last;
    let nextFrame = last;
    let nextVoice = last;
    const tick = () => {
      if (!running) return;
      const t = now();
      const dt = (t - last) / 1e6;
      last = t;
      for (const p of players) {
        const burst = ((t - t0) / 1e6 + p.phase) % PERIOD_S < BURST_S;
        p.credit += dt * RATE * (burst ? BURST : BASE);
        for (; p.credit >= 1; p.credit--) {
          const [type, , size] = pick();
          const head = `{"t":"${type}","at":${now()},"d":"`;
          const line = `${head}${'0'.repeat(Math.max(0, size - head.length - 3))}"}\n`;
          p.s.write(line);
          count.sent++;
          count.bytes += line.length;
        }
      }
      for (; nextVoice <= t; nextVoice += 20_000) {
        for (const r of talkers) {
          const m = r.mouths[Math.floor((t / 1000 + r.t0) / 4000) % r.mouths.length]; // they take turns of 4 s
          const b = Buffer.alloc(100);
          b[0] = 1;
          b[1] = 1;
          m.token.copy(b, 2);
          b.writeUInt16BE(m.seq++ & 0xffff, 18);
          b.writeBigUInt64BE(BigInt(now()), 20);
          m.u.send(b, m.port, '127.0.0.1');
          count.udpSent++;
        }
      }
      for (; nextFrame <= t; nextFrame += 67_000) {
        for (const s of publishers) {
          s.write(`{"t":"fr","w":240,"h":160,"z":"p5d","at":${now()},"d":"${frame}"}\n`);
          count.frames++;
        }
      }
      setTimeout(tick, 10);
    };
    tick();
  }

  process.on('message', async (m) => {
    if (m.fill) {
      try {
        for (let i = 0; i < m.fill; i += 20) {
          await Promise.all(Array.from({ length: Math.min(20, m.fill - i) }, () => room(m.port, m.voicePort)));
        }
        process.send({ filled: true });
      } catch (e) { process.send({ filled: false, why: String(e.message ?? e).slice(0, 200) }); }
    } else if (m === 'start') start();
    else if (m === 'stop') {
      running = false;
      setTimeout(() => process.send({ count, hist: sparse(hist), udpHist: sparse(udpHist), cpu: process.cpuUsage() }), 2000);
    } else if (m === 'end') process.exit(0);
  });
}

const sparse = (h) => { const out = []; h.forEach((n, i) => { if (n) out.push([i, n]); }); return out; };

function quantiles(parts) {
  const h = new Float64Array(100_001);
  let total = 0;
  for (const part of parts) for (const [i, n] of part) { h[i] += n; total += n; }
  return [0.5, 0.95, 0.99].map((q) => {
    let seen = 0;
    for (let i = 0; i < h.length; i++) if ((seen += h[i]) >= total * q && total) return i / 10;
    return NaN;
  });
}

// Linux: datagrams the system threw away because a socket's receive buffer was full. `relay`: the voice socket alone; `all`: the whole
// machine, so the players' sockets too (and anything else running).
function udpDrops(voicePort) {
  try {
    const [head, row] = readFileSync('/proc/net/snmp', 'utf8').split('\n').filter((l) => l.startsWith('Udp:')).map((l) => l.split(' '));
    const port = `:${voicePort.toString(16).toUpperCase().padStart(4, '0')}`;
    const mine = readFileSync('/proc/net/udp', 'utf8').split('\n').map((l) => l.trim().split(/\s+/)).filter((c) => c[1]?.endsWith(port));
    return { all: Number(row[head.indexOf('RcvbufErrors')]), relay: mine.reduce((n, c) => n + Number(c.at(-1)), 0) };
  } catch { return { all: 0, relay: 0 }; }
}

function memoryUsed() {
  try {
    const t = readFileSync('/proc/meminfo', 'utf8');
    const kb = (k) => Number(new RegExp(`${k}:\\s+(\\d+)`).exec(t)[1]);
    return 100 * (1 - kb('MemAvailable') / kb('MemTotal'));
  } catch { return 0; }
}

/** One size: returns why it broke, or '' when the relay carried it. */
async function measure(rooms) {
  const answer = (child) => new Promise((ok) => { child.once('message', ok); });
  const relay = fork(SELF, ['--relay']);
  const { port, voicePort } = await answer(relay);
  const ask = (m = 'usage') => { const a = answer(relay); relay.send(m); return a; };
  const n = Math.min(CLIENTS, rooms);
  const clients = Array.from({ length: n }, () => fork(SELF, ['--client']));
  const all = () => Promise.all(clients.map(answer));
  let peakMem = 0;
  let peakRss = 0;
  let stopped = false;
  const watch = setInterval(() => {
    peakMem = Math.max(peakMem, memoryUsed());
    if (peakMem > MEM_STOP) stopped = true;
  }, 500);
  try {
    let replies = all();
    clients.forEach((c, i) => c.send({ fill: Math.floor(rooms / n) + (i < rooms % n ? 1 : 0), port, voicePort }));
    const filled = await replies;
    const bad = filled.find((f) => !f.filled);
    if (bad) return `could not fill: ${bad.why}`;
    if (stopped) return `memory of the machine past ${MEM_STOP} % while filling`;
    await wait(500);
    const idle = await ask('reset');
    const drops0 = udpDrops(voicePort);
    const t0 = now();
    clients.forEach((c) => c.send('start'));
    while (now() - t0 < SECONDS * 1e6 && !stopped) {
      await wait(1000);
      peakRss = Math.max(peakRss, (await ask()).rss);
    }
    const secs = (now() - t0) / 1e6;
    const busy = await ask();
    replies = all();
    clients.forEach((c) => c.send('stop'));
    const out = await replies;
    const end = await ask();
    const drops1 = udpDrops(voicePort);
    const sum = (k) => out.reduce((a, o) => a + o.count[k], 0);
    const cpu = (busy.cpu.user + busy.cpu.system - idle.cpu.user - idle.cpu.system) / 1e4 / secs;
    const clientCpu = Math.max(...out.map((o) => (o.cpu.user + o.cpu.system) / 1e4 / secs));
    const [p50, p95, p99] = quantiles(out.map((o) => o.hist));
    const lost = sum('sent') - sum('got') / (SCENARIO === 'picture' ? 2 : 1); // a trio line reaches both others
    const players = rooms * (SCENARIO === 'picture' ? 3 : 2);
    let line = `${String(rooms).padStart(5)} rooms  ${secs.toFixed(0)} s  msg/s in ${Math.round(sum('sent') / secs)}  ` +
      `KB/s in ${Math.round((end.stats.bytesIn - idle.stats.bytesIn) / 1024 / secs)} out ${Math.round((end.stats.bytesOut - idle.stats.bytesOut) / 1024 / secs)}  ` +
      `B/s per player ${Math.round(sum('bytes') / secs / players)}  delay ms p50 ${p50} p95 ${p95} p99 ${p99}  ` +
      `relay cpu ${cpu.toFixed(1)} % of a core, rss ${Math.round(peakRss / 1048576)} MB, loop p99 ${busy.loop.toFixed(0)} ms  ` +
      `busiest client process ${clientCpu.toFixed(0)} %  machine memory ${peakMem.toFixed(0)} %  lost ${Math.round(lost)}  errors ${sum('errors')}  closed ${sum('closed')}  ` +
      `backlog drops ${end.stats.backlogDrops}  rate drops ${end.stats.rateDrops}`;
    const [u50, u95, u99] = quantiles(out.map((o) => o.udpHist));
    if (SCENARIO === 'voice') {
      line += `\n       voice: packets sent ${sum('udpSent')} got ${sum('udpGot')}  delay ms p50 ${u50} p95 ${u95} p99 ${u99}  ` +
        `KB/s in ${Math.round(sum('udpSent') * 100 / 1024 / secs)} out ${Math.round(sum('udpGot') * 85 / 1024 / secs)} (payload, no IP headers)`;
      const voice = (k) => end.voice[k] - idle.voice[k];
      line += `\n       where voice was lost: the relay read ${voice('rx')} of ${sum('udpSent')} (its socket dropped ${drops1.relay - drops0.relay}, ` +
        `its rate limit shed ${voice('dropRate')}), sent on ${voice('fwd')}; receive-buffer drops on the whole machine ${drops1.all - drops0.all}`;
    }
    if (SCENARIO === 'picture') line += `\n       pictures: published ${sum('frames')} delivered ${sum('framesGot')}  KB/s out ${Math.round(sum('framesGot') * 5.45 / secs)}  delay ms p50 ${u50} p95 ${u95} p99 ${u99}`;
    console.log(line);
    if (stopped) return `memory of the machine past ${MEM_STOP} %`;
    if (lost > 0 || sum('errors') || sum('closed')) return 'messages lost or connections refused';
    if (p99 > BREAK_P99_MS) return clientCpu > 85 ? 'delay, with the client processes saturated' : 'delay';
    return '';
  } finally {
    clearInterval(watch);
    clients.forEach((c) => c.kill());
    relay.kill();
  }
}

async function main() {
  const given = process.argv.slice(2).map(Number).filter((x) => x > 0);
  const sizes = given.length ? given : [10, 100, 500, 1000];
  console.log(`scenario ${SCENARIO}, ${SECONDS} s a step, ${CLIENTS} client processes, node ${process.version}`);
  for (let i = 0; i < sizes.length; i++) {
    const why = await measure(sizes[i]);
    if (why) { console.log(`broke at ${sizes[i]} rooms: ${why}`); break; }
    if (process.env.BREAK && i === sizes.length - 1 && sizes[i] < 100_000) sizes.push(sizes[i] * 2);
    await wait(1000);
  }
}
