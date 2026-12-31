// SPDX-License-Identifier: GPL-3.0-or-later

// Battle picture: a recorded battle (a frame sequence) played through the relay to the reserve's viewer client. Run against both relays:
//   node --test server/battle-picture.test.mjs        COOP_RELAY=godot GODOT=<godot> node --test server/battle-picture.test.mjs
// The portal's own code is the client: portal/project/battle_pic_main.gd (mode pub = the fighter's publisher, mode view = the reserve's viewer and its
// status card) runs in a headless Godot (GODOT, else `godot`); Node plays the game seats and a raw slow reader, and reads every frame as a raw viewer.
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import zlib from 'node:zlib';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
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

async function rawView(s, room, seat, more = {}) {
  const v = await connect(s);
  v.send({ t: 'view', room, seat, ...more });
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
    const viewer = godotRun(['view', String(s.port), code, '0', '40000'], (l) => { if (l === 'VIEW live') viewerLive(); });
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

test('the partner\'s screen in a room of two: nothing before asking or after Stop, and only the viewer gets it', { skip: !HAVE_GODOT && 'no Godot (set GODOT)', timeout: 90_000 }, async () => {
  const s = await start();
  try {
    const a = await connect(s);
    a.send({ t: 'create', v: 4 });
    const { room, vk: hostKey } = await a.next();
    const b = await connect(s);
    b.send({ t: 'join', room, v: 4 });
    const { vk: mateKey } = await b.next();
    await new Promise((r) => setTimeout(r, 300));
    a.msgs.length = 0;
    b.msgs.length = 0;
    const raw = await rawView(s, room, 0, { private: true, k: mateKey });
    const codeOnly = await rawView(s, room, 0); // somebody with the room code and no secret
    const other = await rawView(s, room, 1, { private: true, k: hostKey }); // the other seat's channel: nothing of this screen belongs there
    let viewerLive;
    const live = new Promise((r) => { viewerLive = r; });
    const viewer = godotRun(['sview', String(s.port), room, '0', '30000', mateKey], (l) => { if (l === 'SVIEW live') viewerLive(); });
    await Promise.race([live, viewer.done.then((o) => { throw new Error(`the viewer never went live:\n${o}`); })]);
    let quiet;
    let stopped;
    const fighter = godotRun(['spub', String(s.port), room, '0', hostKey], (l) => {
      if (l === 'SPUB quiet') quiet = raw.msgs.length;
      if (l === 'SPUB stopped') setTimeout(() => { stopped = raw.msgs.length; }, 250);
    });
    const pubOut = await fighter.done;
    const pub = /SPUB before=(\d+) sent=(\d+) after_stop=(\d+)/.exec(pubOut);
    assert.ok(pub, pubOut);
    assert.equal(Number(pub[1]), 0, 'nothing is encoded before anybody asks');
    assert.ok(Number(pub[2]) >= 5, `frames left once asked (${pub[2]})`);
    assert.equal(Number(pub[3]), 0, 'nothing is encoded after Stop');
    assert.equal(quiet, 0, 'nothing arrives before asking');
    assert.equal(raw.msgs.length, stopped, 'nothing arrives after Stop');
    assert.ok(raw.msgs.length >= 5 && raw.msgs.every((m) => m.t === 'fr' && m.from === 0 && m.w === 240 && m.h === 160 && m.z === 'p5d'));
    assert.ok(Math.max(...raw.lens) < CAP);
    const out = await viewer.done;
    assert.match(out, /SVIEW shown=true gone=true size=240x160/, out);
    assert.deepEqual([a, b, other, codeOnly].flatMap((x) => x.msgs.filter((m) => m.t === 'fr')), []);
  } finally {
    await s.stop();
  }
});

// The publisher of a battle's picture is told how many watch its seat, so that with nobody it need send nothing
const heard = async (c) => { await new Promise((r) => setTimeout(r, 150)); return c.msgs.splice(0).filter((m) => m.t !== 'pong'); };
const count = (n) => ({ t: 'viewers', n });

async function publisher(s, code, seat) {
  const p = await connect(s);
  p.send({ t: 'view', room: code, seat, pub: true });
  const first = await p.next();
  assert.equal(first.t, 'viewing');
  return { p, first };
}

test('a publisher is told how many watch its seat, at first and at each change', async () => {
  const s = await start();
  try {
    const { a, b, c, code } = await trio(s);
    const { p, first } = await publisher(s, code, 0);
    assert.equal(first.viewers, 0);
    const one = await connect(s);
    one.send({ t: 'view', room: code, seat: 0 });
    assert.deepEqual(await one.next(), { t: 'viewing', room: code, seat: 0, pub: false }, 'a viewer is told no count');
    assert.deepEqual(await heard(p), [count(1)]);
    const elsewhere = await rawView(s, code, 1);
    assert.deepEqual(await heard(p), [], 'the other seat\'s viewers are not this one\'s');
    const two = await rawView(s, code, 0);
    assert.deepEqual(await heard(p), [count(2)]);
    one.send({ t: 'leave' });
    assert.deepEqual(await heard(p), [count(1)]);
    p.send({ t: 'fr', w: 240, h: 160, z: 'p5d', d: 'AAAA' });
    assert.equal((await two.next()).d, 'AAAA', 'the one who stayed still sees');
    two.sock.destroy();
    assert.deepEqual(await heard(p), [count(0)], 'a viewer that drops');
    elsewhere.send({ t: 'leave' });
    // the publisher reconnects while somebody watches
    const three = await rawView(s, code, 0);
    assert.deepEqual(await heard(p), [count(1)]);
    p.sock.destroy();
    const again = await publisher(s, code, 0);
    assert.equal(again.first.viewers, 1);
    three.send({ t: 'leave' });
    assert.deepEqual(await heard(again.p), [count(0)]);
    assert.deepEqual([a, b, c].flatMap((x) => x.msgs), [], 'the game seats hear none of it');
  } finally {
    await s.stop();
  }
});

test('a viewer the relay cuts for saying nothing is no longer counted', async () => {
  const s = await start({ idleMs: 1000 });
  try {
    const { code } = await trio(s);
    const { p } = await publisher(s, code, 0);
    const alive = setInterval(() => p.send({ t: 'ping' }), 200);
    try {
      await rawView(s, code, 0); // and then not a word
      await new Promise((r) => setTimeout(r, 2000));
    } finally {
      clearInterval(alive);
    }
    assert.deepEqual(await heard(p), [count(1), count(0)]);
  } finally {
    await s.stop();
  }
});

test('the fighter\'s app sends only while somebody watches, and at once to who arrives in the middle', { skip: !HAVE_GODOT && 'no Godot (set GODOT)', timeout: 90_000 }, async () => {
  const s = await start();
  try {
    const { code } = await trio(s);
    let up;
    const alone = new Promise((r) => { up = r; });
    const fighter = godotRun(['fpub', String(s.port), code, '0', '9000'], (l) => { if (l.startsWith('FPUB n=0')) up(); });
    await Promise.race([alone, fighter.done.then((o) => { throw new Error(`the fighter was never told that nobody watches:\n${o}`); })]);
    await new Promise((r) => setTimeout(r, 1500)); // a battle that nobody watches, on a still screen
    const t0 = Date.now();
    const v = await rawView(s, code, 0);
    assert.equal((await v.next()).t, 'fr');
    const waited = Date.now() - t0;
    assert.ok(waited < 700, `a picture at once (${waited} ms)`);
    v.send({ t: 'leave' });
    const out = await fighter.done;
    const told = [...out.matchAll(/FPUB n=(\d+) sent=(\d+)/g)].map((m) => [Number(m[1]), Number(m[2])]);
    const end = /FPUB end=(\d+)/.exec(out);
    assert.ok(end, out);
    assert.deepEqual(told.map((t) => t[0]), [0, 1, 0], out);
    assert.equal(told[1][1], told[0][1], `nothing is encoded while nobody watches\n${out}`);
    assert.ok(told[2][1] > told[1][1], `sent while somebody watched\n${out}`);
    assert.equal(Number(end[1]), told[2][1], `nor after the last one left\n${out}`);
  } finally {
    await s.stop();
  }
});

// Alpha 4's app as the publisher: the new word on its channel is one it does not know
const OLD_APP = 'c4d132606';
const oldView = spawnSync('git', ['-C', PROJECT, 'show', `${OLD_APP}:portal/project/battle_view.gd`], { encoding: 'utf8', windowsHide: true });
const OLD_DRIVER = `extends SceneTree
func _initialize() -> void:
\tvar a := OS.get_cmdline_user_args()
\tvar v = load(a[0]).new()
\tv.start("127.0.0.1", int(a[1]), a[2], 0, true)
\tvar t0 := Time.get_ticks_msec()
\tvar last := t0
\twhile Time.get_ticks_msec() - t0 < 6000:
\t\tv.poll()
\t\tif v.live and Time.get_ticks_msec() - last > 100:
\t\t\tlast = Time.get_ticks_msec()
\t\t\tv.publish({"w": 240, "h": 160, "z": "p5d", "d": "AAAA"})
\t\tawait process_frame
\tprint("OLD live=%s error=%s written=%d" % [v.live, v.error_code, v.frames_out])
\tquit()
`;

test('an app of before, publishing, takes no notice of the count and goes on sending', { skip: (!HAVE_GODOT && 'no Godot (set GODOT)') || (oldView.status !== 0 && 'that release is not here'), timeout: 60_000 }, async () => {
  const s = await start();
  const dir = mkdtempSync(join(tmpdir(), 'old-app-'));
  try {
    writeFileSync(join(dir, 'old_view.gd'), oldView.stdout);
    writeFileSync(join(dir, 'driver.gd'), OLD_DRIVER);
    const { code } = await trio(s);
    const first = await rawView(s, code, 0);
    const app = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', join(dir, 'driver.gd'), '--', join(dir, 'old_view.gd'), String(s.port), code], { windowsHide: true });
    let out = '';
    app.stdout.on('data', (d) => { out += d; });
    app.stderr.on('data', (d) => { out += d; });
    const done = new Promise((r) => app.on('exit', r));
    assert.equal((await first.next()).t, 'fr');
    first.send({ t: 'leave' }); // it is told 0, and sends on
    const second = await rawView(s, code, 0); // and 1
    assert.equal((await second.next()).t, 'fr');
    await done;
    assert.match(out, /OLD live=true error= written=[1-9]/, out);
    assert.doesNotMatch(out, /SCRIPT ERROR/, out);
  } finally {
    rmSync(dir, { recursive: true, force: true });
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
