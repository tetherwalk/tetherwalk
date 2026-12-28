// SPDX-License-Identifier: GPL-3.0-or-later

// The mod's own network code (gf_bridge.lua, standard Lua 5.4) against the real Node relay, with the host's upload cut in the
// middle of its deliveries (server/bad-network.mjs): the partner gets every one, once and in order. And with a player whose
// connection died unseen and whose new one takes the seat over: both games keep what was written meanwhile. Run by hand:
//   node --test lua/test/gf_bridge.test.mjs
import { test } from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import readline from 'node:readline';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { createServer } from '../../server/server.mjs';
import { createBadNetwork, wait } from '../../server/bad-network.mjs';

const GIFTS = 40;

test('deliveries cut on their way up all arrive once', { timeout: 120_000 }, async () => {
  const { server } = createServer({});
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const port = server.address().port;
  const proxy = await createBadNetwork({ port, latencyMs: 5 });
  const lua = spawn('lua', [fileURLToPath(new URL('gf_bridge.lua', import.meta.url))], { stdio: ['pipe', 'pipe', 'inherit'] });
  const lines = readline.createInterface({ input: lua.stdout })[Symbol.asyncIterator]();
  const socks = new Map();
  let events = [];

  async function tick(more = {}) {
    lua.stdin.write(`${JSON.stringify({ events, ...more })}\n`);
    events = [];
    const out = JSON.parse((await lines.next()).value);
    for (const o of Object.values(out.ops)) {
      if (o.op === 'connect') {
        const s = net.connect(o.port, '127.0.0.1');
        s.setEncoding('utf8');
        s.on('data', (data) => events.push({ id: o.id, data }));
        s.on('error', () => {});
        s.on('close', () => { if (socks.delete(o.id)) events.push({ id: o.id }); });
        socks.set(o.id, s);
      } else if (o.op === 'send') socks.get(o.id)?.write(o.data);
      else { const s = socks.get(o.id); socks.delete(o.id); s?.destroy(); }
    }
    await wait(1);
    return out;
  }
  async function until(what, done, more) {
    for (let n = 0; n < 5000; n++) {
      const out = await tick(n === 0 ? more : {});
      if (done(out)) return out;
    }
    throw new Error(`no ${what}`);
  }

  try {
    const { room } = await until('room', (o) => o.room, { host: proxy.port });
    await until('partner', (o) => o.together, { join: { room, port } });
    let cuts = 0;
    for (let i = 1; i <= GIFTS; i++) {
      await until('partner back', (o) => o.together);
      const link = proxy.links.at(-1);
      // every third one dies in the middle of its line
      if (i % 3 === 0) { link.cutToRelay('"gf"'); cuts++; }
      await tick({ give: i });
      if (i % 3 === 0) await until('cut', () => link.dead);
    }
    const out = await until('all answered', (o) => o.waiting === 0 && Object.values(o.got).length >= GIFTS);
    assert.deepEqual(Object.values(out.got), Array.from({ length: GIFTS }, (_, i) => i + 1));
    assert.ok(proxy.links.length > cuts, `${cuts} uploads cut, ${proxy.links.length} connections`);
  } finally {
    lua.kill();
    for (const s of socks.values()) s.destroy();
    await proxy.close();
    server.close();
    server.closeAllConnections?.();
  }
});

// Client 2's connection dies and nobody tells the relay; its new one takes the seat with the seat's secret. Client 1 writes before it
// reads the news: `before` = the relay passes the write on before the new connection comes (it is lost with the old one), else after it.
for (const before of [false, true]) test(`a story write ${before ? 'lost with a dead connection' : 'on its way as a seat is taken over'} leaves one story`, { timeout: 120_000 }, async () => {
  const { server } = createServer({});
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const port = server.address().port;
  const lua = spawn('lua', [fileURLToPath(new URL('gf_bridge.lua', import.meta.url))], { stdio: ['pipe', 'pipe', 'inherit'] });
  const lines = readline.createInterface({ input: lua.stdout })[Symbol.asyncIterator]();
  const socks = new Map();
  const dead = [];
  const seen = []; // what client 1 was sent while its line stood still
  let events = [], hold = false, unseen = false, first = null;
  const READ = [0x500, 0x92];

  async function tick(more = {}) {
    const now = events.filter((e) => !(hold && e.id === first));
    seen.push(...events.filter((e) => hold && e.id === first));
    events = [];
    lua.stdin.write(`${JSON.stringify({ events: now, read: READ, ...more })}\n`);
    const out = JSON.parse((await lines.next()).value);
    for (const o of Object.values(out.ops)) {
      if (o.op === 'connect') {
        const s = net.connect(o.port, '127.0.0.1');
        s.setEncoding('utf8');
        s.on('data', (data) => events.push({ id: o.id, data }));
        s.on('error', () => {});
        s.on('close', () => { if (socks.delete(o.id)) events.push({ id: o.id }); });
        socks.set(o.id, s);
        first ??= o.id;
      } else if (o.op === 'send') socks.get(o.id)?.write(o.data);
      else { const s = socks.get(o.id); socks.delete(o.id); if (unseen) { s.removeAllListeners('data'); s.resume(); dead.push(s); } else s?.destroy(); }
    }
    await wait(1);
    return out;
  }
  async function until(what, done, more) {
    for (let n = 0; n < 5000; n++) {
      const out = await tick(n === 0 ? more : {});
      if (done(out)) return out;
    }
    throw new Error(`no ${what}`);
  }
  const both = (o, v) => o.stories[0] === v && o.stories[1] === v;
  const heard = (t) => seen.some((e) => e.data?.includes(`"t":"${t}"`));

  try {
    const { room } = await until('room', (o) => o.room, { host: port });
    await until('partner', (o) => o.together, { join: { room, port } });
    for (let i = 0; i < 60; i++) await tick();
    await until('the first story', (o) => both(o, '1 5'), { story: [1, 0x500, 1, 0x92, 5] });
    for (let i = 0; i < 60; i++) await tick();
    unseen = true;
    hold = true;
    if (before) { await tick({ lost: 2 }); await until('the write passed on', () => heard('pong'), { story: [1, 0x500, 0, 0x92, 4] }); }
    await until('the seat taken over', () => heard('peer_joined'), before ? {} : { lost: 2 });
    if (!before) for (let i = 0; i < 30; i++) await tick(i === 0 ? { story: [1, 0x500, 0, 0x92, 4] } : {});
    hold = false;
    events = [...seen, ...events];
    let out;
    for (let i = 0; i < 300; i++) out = await tick();
    assert.equal(out.stories[0], out.stories[1]);
    if (!before) assert.equal(out.stories[0], '0 4', 'the write stands');
    assert.ok(out.together && dead.length === 1);
  } finally {
    lua.kill();
    for (const s of [...socks.values(), ...dead]) s.destroy();
    server.close();
    server.closeAllConnections?.();
  }
});
