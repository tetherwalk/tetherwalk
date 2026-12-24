// SPDX-License-Identifier: GPL-3.0-or-later

// Does the relay grow? Short rooms that open, play, drop, rejoin, close or are abandoned, from many loopback addresses, for minutes;
// every minute the relay (its own process) collects garbage and reports its memory and the size of everything it keeps.
//   node server/soak.mjs        MINUTES=25  LIVES=200 (rooms being lived at once)
// Local only. After the load stops it waits for the rooms to expire: everything must go back to zero.
import net from 'node:net';
import { fork } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const MINUTES = Number(process.env.MINUTES ?? 25);
const LIVES = Number(process.env.LIVES ?? 200);
const TTL_MS = 60_000;
const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

if (process.argv[2] === '--relay') {
  const { createServer } = await import('./server.mjs');
  const { createVoiceForwarder } = await import('./voice.mjs');
  const voice = createVoiceForwarder({});
  await voice.start(0, '127.0.0.1');
  const r = createServer({ voice, exemptLoopback: false, roomTtlMs: TTL_MS, roomSpareMs: 20_000, muteMs: 30_000, badJoinsWindowMs: 5000,
    badJoinsMaxLockMs: 20_000, roomIdleMs: 120_000, maxRooms: 3000, statsMs: 0 });
  r.server.listen(0, '127.0.0.1', () => process.send({ port: r.server.address().port }));
  process.on('message', () => {
    global.gc(); global.gc();
    const m = process.memoryUsage();
    process.send({ rss: m.rss, heap: m.heapUsed, external: m.external, handles: process.getActiveResourcesInfo().length,
      voice: voice.slots(), ...r.kept(), bad: r.stats.badCodes });
  });
} else await main();

async function main() {
  const relay = fork(fileURLToPath(import.meta.url), ['--relay'], { execArgv: ['--expose-gc'] });
  const answer = () => new Promise((ok) => { relay.once('message', ok); });
  const { port } = await answer();
  let lives = 0;
  let addr = 0;
  let stop = false;

  const dial = (from) => {
    const sock = net.connect({ port, host: '127.0.0.1', localAddress: from });
    const waiting = [];
    let rest = '';
    sock.setEncoding('utf8');
    sock.on('data', (d) => {
      const p = (rest + d).split('\n');
      rest = p.pop();
      for (const line of p) if (waiting.length && line.startsWith(`{"t":"${waiting[0].type}`)) waiting.shift().ok(JSON.parse(line));
    });
    sock.on('error', () => {});
    const say = (m) => sock.write(`${JSON.stringify(m)}\n`);
    const ask = (m, type) => new Promise((ok) => { waiting.push({ type, ok }); say(m); setTimeout(() => ok(null), 3000).unref(); });
    return { sock, say, ask };
  };

  async function life() {
    const from = `127.${1 + (addr % 20)}.${(addr >> 8) % 250}.${1 + (addr++ % 250)}`;
    const n = Math.random() < 0.3 ? 3 : 2;
    const host = dial(from);
    const made = await host.ask({ t: 'create', v: 4, ...(n === 3 ? { n } : {}) }, 'joined');
    if (!made) return host.sock.destroy();
    const all = [{ ...host, joined: made, seat: 0 }];
    for (let i = 1; i < n; i++) {
      const p = dial(from);
      const joined = await p.ask({ t: 'join', room: made.room, v: 4 }, 'joined');
      if (joined) all.push({ ...p, joined, seat: i }); else p.sock.destroy();
    }
    if (Math.random() < 0.2) all[0].say({ t: 'voice' });
    if (Math.random() < 0.2) {
      const v = dial(from);
      await v.ask({ t: 'view', room: made.room, seat: 0, k: all.at(-1).joined.vk }, 'viewing');
      all.push({ ...v, viewer: true });
    }
    const until = Date.now() + 500 + Math.random() * 8000;
    while (Date.now() < until && !stop) {
      for (const p of all) {
        if (p.viewer) continue;
        p.say({ t: 'pos', x: 1, y: 2 });
        if (Math.random() < 0.1) p.say({ t: 'gf', k: 1, i: 13, n: 1 });
      }
      await wait(200);
    }
    if (Math.random() < 0.3 && all[1]) { // a drop and a rejoin of the same seat
      all[1].sock.destroy();
      await wait(100);
      const p = dial(from);
      const joined = await p.ask({ t: 'join', room: made.room, seat: 1, v: 4, k: all[1].joined.vk }, 'joined');
      if (joined) all[1] = { ...p, joined, seat: 1 };
      p.say({ t: 'hi', n: 0, q: 0 });
    }
    if (Math.random() < 0.1) { const g = dial(from); for (let i = 0; i < 10; i++) g.say({ t: 'join', room: 'ZZZZ' }); await wait(100); g.sock.destroy(); }
    const how = Math.random();
    if (how < 0.4) for (const p of all) p.say({ t: 'leave' }); // closed on purpose
    if (how < 0.9) { await wait(50); for (const p of all) p.sock.destroy(); } // dropped, or left and gone
    // else: the sockets stay open and silent, for the relay to drop
    lives++;
    return undefined;
  }

  const sample = async (label) => {
    const a = answer();
    relay.send('sample');
    const m = await a;
    console.log(`${label}  lives ${lives}  rss ${(m.rss / 1048576).toFixed(0)} MB  heap ${(m.heap / 1048576).toFixed(1)} MB  external ${(m.external / 1048576).toFixed(1)} MB  ` +
      `rooms ${m.rooms}  views ${m.views}  queued ${m.queued}  addresses ${m.addresses}  guesses ${m.guesses}  sockets ${m.sockets}  voice ${m.voice}  handles ${m.handles}`);
  };

  await sample('start   ');
  const t0 = Date.now();
  const workers = Array.from({ length: LIVES }, async () => { await wait(Math.random() * 5000); while (!stop) await life().catch(() => {}); });
  for (let i = 1; i <= MINUTES; i++) {
    await wait(t0 + i * 60_000 - Date.now());
    await sample(`min ${String(i).padStart(3)} `);
  }
  stop = true;
  await Promise.all(workers);
  await wait(TTL_MS + 70_000);
  const last = dial('127.0.0.1'); // a create sweeps what expired
  await last.ask({ t: 'create' }, 'joined');
  last.say({ t: 'leave' });
  await wait(200);
  last.sock.destroy();
  await wait(200);
  await sample('drained ');
  relay.kill();
  process.exit(0);
}
