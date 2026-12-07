// SPDX-License-Identifier: GPL-3.0-or-later

// Battle picture: a recorded battle (a frame sequence) played through the relay to the reserve's viewer client. Run against both relays:
//   node --test server/battle-picture.test.mjs        COOP_RELAY=godot GODOT=<godot> node --test server/battle-picture.test.mjs
// The portal's own code is the client: portal/project/battle_pic_main.gd (mode pub = the fighter's publisher, mode view = the reserve's viewer and its
// status card) runs in a headless Godot (GODOT, else `godot`); Node plays the game seats and a raw slow reader, and reads every frame as a raw viewer.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import zlib from 'node:zlib';
import { spawn, spawnSync } from 'node:child_process';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { startRelay, RELAY } from './relay-under-test.mjs';

const PROJECT = join(dirname(fileURLToPath(import.meta.url)), '..', 'portal', 'project');
const GODOT = process.env.GODOT ?? 'godot';
const HAVE_GODOT = spawnSync(GODOT, ['--version'], { windowsHide: true }).status === 0;
const FRAMES = 50;
const CAP = 48 * 1024;

async function start(opts) {
  const s = await startRelay(opts);
  const stop = s.stop;
  s.clients = [];
  s.stop = async () => { for (const c of s.clients) c.sock.destroy(); await stop(); };
  return s;
}

async function connect(s) {
  const sock = net.connect(s.port, '127.0.0.1');
  sock.setEncoding('utf8');
  const c = { sock, msgs: [], waiters: [], lens: [], at: [] };
  let buf = '';
  sock.on('data', (d) => {
    buf += d;
    let nl;
    while ((nl = buf.indexOf('\n')) >= 0) {
      const line = buf.slice(0, nl);
      const m = JSON.parse(line);
      buf = buf.slice(nl + 1);
      c.lens.push(line.length); c.at.push(Date.now());
      const w = c.waiters.shift();
      if (w) w(m); else c.msgs.push(m);
    }
  });
  sock.on('error', () => {});
  c.send = (m) => sock.write(JSON.stringify(m) + '\n');
  c.next = () => c.msgs.length ? Promise.resolve(c.msgs.shift())
    : new Promise((res, rej) => { c.waiters.push(res); setTimeout(() => rej(new Error('timed out waiting for a message')), 4000); });
  await new Promise((r) => sock.once('connect', r));
  s.clients.push(c);
  return c;
}

async function trio(s) {
  const a = await connect(s);
  a.send({ t: 'create', n: 3 });
  const j = await a.next();
  await a.next();
  const b = await connect(s);
  b.send({ t: 'join', room: j.room });
  await b.next(); await b.next(); await a.next(); await a.next();
  const c = await connect(s);
  c.send({ t: 'join', room: j.room });
  await c.next(); await c.next();
  for (const x of [a, b]) { await x.next(); await x.next(); }
  return { a, b, c, code: j.room };
}

async function rawView(s, room, seat) {
  const v = await connect(s);
  v.send({ t: 'view', room, seat });
  assert.equal((await v.next()).t, 'viewing');
  return v;
}

// The recorded battle's frame number: the HP bar of battle_pic_main.gd battle_frame(i) is 58 - i pixels wide on row 94 (RGB565 green 7/49/7).
function seqOf(msg) {
  const raw = zlib.inflateSync(Buffer.from(msg.d, 'base64'));
  assert.equal(raw.length, msg.w * msg.h * 2);
  let n = 0;
  for (let x = 21; x < 21 + 60; x++) {
    const px = raw.readUInt16LE((94 * msg.w + x) * 2);
    if (px === ((7 << 11) | (49 << 5) | 7)) n++;
  }
  return 58 - n;
}

// A headless Godot running battle_pic_main.gd; resolves with its stdout lines. onLine sees each line as it arrives.
function godotRun(args, onLine) {
  const p = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://battle_pic_main.gd', '--', ...args], { windowsHide: true });
  let out = '';
  let line = '';
  p.stdout.setEncoding('utf8');
  p.stdout.on('data', (d) => {
    out += d;
    const lines = (line + d).split('\n');
    line = lines.pop();
    for (const l of lines) onLine?.(l);
  });
  p.stderr.on('data', (d) => { out += d; });
  const done = new Promise((res) => p.on('exit', () => res(out)));
  return { done, kill: () => p.kill() };
}

test('the battle picture: a recorded battle through the relay to the reserve, with the card when the frames stop', { skip: !HAVE_GODOT && 'no Godot (set GODOT)', timeout: 90_000 }, async () => {
  const s = await start();
  try {
    const { a, b, c, code } = await trio(s);
    const raw = await rawView(s, code, 0); // reads everything, as the reserve would
    const slow = await rawView(s, code, 0);
    slow.sock.pause(); // reads nothing while the battle plays
    let viewerLive;
    const live = new Promise((r) => { viewerLive = r; });
    // the reserve's portal: the real viewer client and the picture's card logic; the fighter starts once it is live
    const viewer = godotRun(['view', String(s.port), code, '0', '6500'], (l) => { if (l === 'VIEW live') viewerLive(); });
    await Promise.race([live, viewer.done.then((o) => { throw new Error(`the viewer never went live:\n${o}`); })]);
    const t0 = Date.now();
    // the fighter: 50 frames, one every 20 ms (50 a second, over the 15 a second the relay allows)
    const fighter = godotRun(['pub', String(s.port), code, '0', String(FRAMES), '20']);
    const pubOut = await fighter.done;
    const pub = /PUB sent=(\d+) written=(\d+) bytes_max=(\d+) enc_us_max=(\d+)/.exec(pubOut);
    assert.ok(pub, pubOut);
    const published = Number(pub[1]);
    assert.equal(published, FRAMES);
    assert.ok(Number(pub[3]) < CAP, `a frame under the 48 KB cap (${pub[3]} B)`);
    await new Promise((r) => setTimeout(r, 400));

    // the raw viewer: frames under the cap, at most 15 a second, in order, ending on the newest
    const frames = [];
    while (raw.msgs.length) frames.push(raw.msgs.shift());
    assert.ok(frames.length >= 3 && frames.length < published, `the relay coalesced the fast publisher (${frames.length} of ${published})`);
    assert.ok(frames.every((m) => m.t === 'fr' && m.from === 0 && m.w === 240 && m.h === 160 && m.z === 'p5d'));
    assert.ok(Math.max(...raw.lens) < CAP, `frames under the cap (max ${Math.max(...raw.lens)} B)`);
    const seqs = frames.map(seqOf);
    assert.deepEqual([...seqs].sort((x, y) => x - y), seqs, 'frames arrive in order');
    assert.equal(seqs.at(-1), FRAMES - 1, 'the last frame the fighter sent is the one that arrives last');
    const span = (raw.at.at(-1) - raw.at[0]) / 1000;
    const rate = (frames.length - 1) / span;
    assert.ok(rate <= 16, `about 15 frames a second at most (${rate.toFixed(1)}/s)`);

    // the slow reader gets the newest, not the backlog
    slow.sock.resume();
    await new Promise((r) => setTimeout(r, 300));
    const got = [];
    while (slow.msgs.length) got.push(slow.msgs.shift());
    assert.ok(got.length >= 1 && got.length <= frames.length, `the slow reader got ${got.length} frames`);
    assert.equal(seqOf(got.at(-1)), FRAMES - 1, 'the slow reader ends on the newest frame');

    // the reserve's client: it got and decoded frames; after they stopped the card took the picture's place, with the fighter, HP and foe
    const out = await viewer.done;
    const first = /VIEW card_at_start=(\w+)/.exec(out);
    const v = /VIEW frames=(\d+) decoded=(\d+) distinct=(\d+) card_after_stop=(\w+) card_lines=(.*)/.exec(out);
    assert.ok(first && v, out);
    assert.equal(first[1], 'true', 'no frame yet: the card');
    assert.ok(Number(v[1]) >= 3 && v[1] === v[2], `every received frame decoded (${v[1]}/${v[2]})`);
    assert.ok(Number(v[3]) >= 3, `the frames differ (${v[3]} distinct)`);
    assert.equal(v[4], 'true', 'frames stopped: the status card shows');
    const lines = JSON.parse(v[5]).join('|');
    assert.match(lines, /TREECKO/);
    assert.match(lines, /ZIGZAGOON/);
    assert.match(lines, /HP 18 \/ 30/);
    assert.match(lines, /HP 7 \/ 12/);

    // the game seats never hear a frame
    await new Promise((r) => setTimeout(r, 150));
    for (const x of [a, b, c]) assert.deepEqual(x.msgs.filter((m) => m.t === 'fr'), []);
    assert.deepEqual([a, b, c].flatMap((x) => x.msgs), []);
    console.log(`battle picture, ${RELAY} relay: ${published} frames published at 50/s, ${frames.length} delivered in ${span.toFixed(2)} s (${rate.toFixed(1)}/s), `
      + `frame ${Math.min(...raw.lens)}-${Math.max(...raw.lens)} B on the wire, encode max ${pub[4]} us, run ${Date.now() - t0} ms`);
  } finally {
    await s.stop();
  }
});

test('the battle picture: the relay refuses a game seat as publisher and a frame to a game seat', async () => {
  const s = await start();
  try {
    const { a, code } = await trio(s);
    a.send({ t: 'fr', w: 240, h: 160, z: 'p5d', d: 'AAAA' });
    assert.equal((await a.next()).code, 'bad_message');
    a.send({ t: 'view', room: code, seat: 1, pub: true });
    assert.equal((await a.next()).code, 'already_in_room');
  } finally {
    await s.stop();
  }
});
