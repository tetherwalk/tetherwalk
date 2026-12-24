// SPDX-License-Identifier: GPL-3.0-or-later

// The mod's own network code (gf_bridge.lua, standard Lua 5.4) against the real Node relay, with the host's upload cut in the
// middle of its deliveries (server/bad-network.mjs): the partner gets every one, once and in order. Run by hand:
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
