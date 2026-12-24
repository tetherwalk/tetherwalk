// SPDX-License-Identifier: GPL-3.0-or-later

// The viewer channel's secret, on both relays (COOP_RELAY=godot): a wrong one is refused, a missing one is accepted by default.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { startRelay } from './relay-under-test.mjs';

const wait = (ms) => new Promise((r) => { setTimeout(r, ms); });

test('viewer secret: given to a client that names its version, checked when a view carries one', async () => {
  const relay = await startRelay();
  const socks = [];
  const dial = () => {
    const sock = net.connect(relay.port, '127.0.0.1');
    socks.push(sock);
    const got = [];
    let rest = '';
    sock.setEncoding('utf8');
    sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
    sock.on('error', () => {});
    const next = async () => { for (let i = 0; i < 300 && !got.length; i++) await wait(10); return got.shift(); };
    return { next, ask: (m) => { sock.write(`${JSON.stringify(m)}\n`); return next(); } };
  };
  try {
    const host = dial();
    const h = await host.ask({ t: 'create', n: 3, v: 4 });
    const mate = dial();
    const m = await mate.ask({ t: 'join', room: h.room, v: 4 });
    assert.match(h.vk, /^[0-9a-f]{24}$/);
    assert.match(m.vk, /^[0-9a-f]{24}$/);
    const view = (more) => dial().ask({ t: 'view', room: h.room, seat: 0, ...more });
    assert.equal((await view({ k: 'ffffffffffffffffffffffff' })).code, 'view_denied');
    assert.equal((await view({ pub: true, k: m.vk })).code, 'view_denied');
    assert.equal((await view({ pub: true, k: h.vk })).t, 'viewing');
    assert.equal((await view({ k: m.vk })).t, 'viewing');
    assert.equal((await view({})).t, 'viewing', 'an app that sends no secret (an older one) still views here');
    const old = await dial().ask({ t: 'join', room: h.room });
    assert.equal(old.t, 'joined');
    assert.equal(old.vk, undefined);
    assert.deepEqual(relay.errors?.() ?? [], []);
  } finally {
    socks.forEach((s) => s.destroy());
    await relay.stop();
  }
});

test('a rejoin with the seat secret takes back that very seat; a wrong one looks like an unknown room', async () => {
  const relay = await startRelay();
  const socks = [];
  const dial = () => {
    const sock = net.connect(relay.port, '127.0.0.1');
    socks.push(sock);
    const got = [];
    let rest = '';
    sock.setEncoding('utf8');
    sock.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); got.push(...p.map((l) => JSON.parse(l))); });
    sock.on('error', () => {});
    const next = async () => { for (let i = 0; i < 300 && !got.length; i++) await wait(10); return got.shift(); };
    return { sock, next, ask: (m) => { sock.write(`${JSON.stringify(m)}\n`); return next(); } };
  };
  try {
    const host = dial();
    const h = await host.ask({ t: 'create', v: 4 });
    const g = await dial().ask({ t: 'join', room: h.room, v: 4 });
    const unknown = await dial().ask({ t: 'join', room: 'ZZZZZZZZ', v: 4, k: g.vk });
    const wrong = await dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: 'f'.repeat(24) });
    assert.deepEqual(wrong, unknown);
    assert.equal(wrong.code, 'no_such_room');
    const back = await dial().ask({ t: 'join', room: h.room, seat: 1, v: 4, k: g.vk });
    assert.deepEqual([back.t, back.host, back.vk], ['joined', false, g.vk]);
  } finally {
    socks.forEach((s) => s.destroy());
    await relay.stop();
  }
});
