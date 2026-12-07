// SPDX-License-Identifier: GPL-3.0-or-later

// What the voice chat's key exchange and idle beat (the `vc` messages, docs/protocol.md "Encryption of the payload") rely on from the relay:
// it forwards them untouched, a trio relay stamps `from` and honours `to`, and they reach nobody outside the room. Node only (no Godot).
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { createServer } from '../server/server.mjs';

const wait = (ms) => new Promise((r) => setTimeout(r, ms));

async function boot() {
  const { server } = createServer({});
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const socks = [];
  const line = async () => {
    const s = net.connect(server.address().port, '127.0.0.1');
    await new Promise((r) => s.once('connect', r));
    s.setEncoding('utf8');
    s.msgs = [];
    let buf = '';
    s.on('data', (d) => { buf += d; let i; while ((i = buf.indexOf('\n')) >= 0) { s.msgs.push(JSON.parse(buf.slice(0, i))); buf = buf.slice(i + 1); } });
    s.on('error', () => {});
    s.say = (m) => s.write(JSON.stringify(m) + '\n');
    s.next = async (pred, ms = 1000) => {
      const t0 = Date.now();
      for (;;) {
        const i = s.msgs.findIndex(pred);
        if (i >= 0) return s.msgs.splice(i, 1)[0];
        if (Date.now() - t0 > ms) throw new Error(`no message; got ${JSON.stringify(s.msgs)}`);
        await wait(5);
      }
    };
    socks.push(s);
    return s;
  };
  return { line, async stop() { socks.forEach((s) => s.destroy()); await new Promise((r) => server.close(r)); } };
}

test('a pair room forwards vc messages untouched to the other seat', async () => {
  const env = await boot();
  try {
    const a = await env.line();
    a.say({ t: 'create' });
    const { room } = await a.next((m) => m.t === 'joined');
    const b = await env.line();
    b.say({ t: 'join', room });
    await b.next((m) => m.t === 'joined');
    const pk = { t: 'vc', k: 'pk', seat: 0, pk: 'ab'.repeat(32) };
    a.say(pk);
    assert.deepEqual(await b.next((m) => m.t === 'vc'), pk);
    const key = { t: 'vc', k: 'key', seat: 1, to: 0, n: 'cd'.repeat(24), c: 'ef'.repeat(48) };
    b.say(key);
    assert.deepEqual(await a.next((m) => m.t === 'vc'), key);
  } finally { await env.stop(); }
});

test('a trio room stamps `from` and delivers a keyed message to its `to` seat only', async () => {
  const env = await boot();
  try {
    const a = await env.line();
    a.say({ t: 'create', n: 3 });
    const { room } = await a.next((m) => m.t === 'joined');
    const b = await env.line();
    b.say({ t: 'join', room });
    await b.next((m) => m.t === 'joined');
    const c = await env.line();
    c.say({ t: 'join', room });
    const jc = await c.next((m) => m.t === 'joined');
    const seatC = jc.seat;
    a.say({ t: 'vc', k: 'pk', seat: 0, pk: '11'.repeat(32) });
    const gb = await b.next((m) => m.t === 'vc');
    const gc = await c.next((m) => m.t === 'vc');
    assert.equal(gb.from, 0);
    assert.equal(gc.from, 0);
    b.say({ t: 'vc', k: 'key', seat: 1, to: seatC, n: '22'.repeat(24), c: '33'.repeat(48) });
    const k = await c.next((m) => m.t === 'vc' && m.k === 'key');
    assert.equal(k.from, 1);
    await wait(60);
    assert.ok(!a.msgs.some((m) => m.t === 'vc' && m.k === 'key'), 'the other seat did not get a message addressed to seat 2');
  } finally { await env.stop(); }
});

test('a vc message from a seat outside any room is refused and reaches nobody', async () => {
  const env = await boot();
  try {
    const a = await env.line();
    a.say({ t: 'create' });
    await a.next((m) => m.t === 'joined');
    const stranger = await env.line();
    stranger.say({ t: 'vc', k: 'pk', seat: 0, pk: '44'.repeat(32) });
    assert.equal((await stranger.next((m) => m.t === 'error')).code, 'not_in_room');
    await wait(50);
    assert.ok(!a.msgs.some((m) => m.t === 'vc'));
  } finally { await env.stop(); }
});
