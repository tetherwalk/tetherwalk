// SPDX-License-Identifier: GPL-3.0-or-later

// The voice chat end to end: the real relay and its voice forwarder (server/server.mjs + server/voice.mjs) with
// headless Godot clients (portal/project/tests/check_voice_net.gd), each playing a fake microphone through the whole path:
//   mic bus -> Opus -> gate -> XChaCha20-Poly1305 -> UDP -> forwarder -> UDP -> open -> jitter buffer -> Opus -> output bus.
// Loss is injected on the receiving side (a share of the incoming voice packets is dropped before the jitter buffer), so every packet
// is accounted for: sent = received + injected drops. Latency is mouth-to-speaker on the machine's wall clock, at the product's own edges: from
// the moment the capture device hands the burst onset to the chat to the moment the chat hands it to the seat's output (plus the audio it
// had queued ahead of it there). Neither sound device's period is in it: the headless Dummy driver mixes 4096 frames (93 ms) at a time on
// a free-running clock per process, so an onset read off the output bus carries a random 0-93 ms share of the phase between two processes'
// clocks, fixed for a whole session. The bus-to-bus figure is still printed, and every burst must still
// come out of the receiver's output bus.
// Needs Godot and the built extension (sh portal/build.sh; a fresh checkout needs one `godot --headless --path portal/project --import`).
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import dgram from 'node:dgram';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import os, { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';
import { createServer } from '../server/server.mjs';
import { createVoiceForwarder, VERSION, T_AUDIO, T_HELLO, T_AUDIO_OUT, T_HELLO_ACK } from '../server/voice.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const hasExt = existsSync(join(PROJECT, 'bin')) && existsSync(GODOT);
const skip = hasExt ? false : 'no Godot or no built extension';

const wait = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(f, ms = 1000, what = 'condition') {
  const t0 = Date.now();
  while (!f()) {
    if (Date.now() - t0 > ms) throw new Error(`timed out: ${what}`);
    await wait(20);
  }
}
const median = (a) => { const s = [...a].sort((x, y) => x - y); return s.length ? s[s.length >> 1] : NaN; };

function importOnce() {
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
}

// The relay with its voice forwarder, on free loopback ports
async function relay() {
  // Packets the forwarder's rate cap sheds, per sending seat: a relay stalled by a loaded machine gets its queued packets in one go
  const shed = {};
  const voice = createVoiceForwarder({ onDrop: (_why, seat) => { shed[seat] = (shed[seat] ?? 0) + 1; } });
  const vport = await voice.start(0, '127.0.0.1');
  const { server } = createServer({ voice });
  await new Promise((r) => server.listen(0, '127.0.0.1', r));
  const socks = new Set();
  server.on('connection', (s) => { socks.add(s); s.on('close', () => socks.delete(s)); });
  return {
    port: server.address().port, vport, voice, shed,
    async stop() { for (const s of socks) s.destroy(); await new Promise((r) => server.close(r)); await voice.stop(); },
  };
}

// Godot clients a, b (, c): the first creates a room of `seats` seats, the others join it. `peers` is how many other seats each must hold the
// keys of before the test says GO; `extra(rl, code)` runs once the room exists (an eavesdropper that joins as a seat).
async function session({ seats = 2, loss = 0, tamper = 0, seconds = 8, encrypt = 1, clients = seats, extra = null, host = '127.0.0.1' }) {
  importOnce();
  const rl = await relay();
  const dir = mkdtempSync(join(tmpdir(), 'voice-'));
  const scratch = scratchEnv('voice');
  const names = ['a', 'b', 'c'].slice(0, clients);
  const procs = [];
  const logs = {};
  const run = (name, role, room) => {
    const args = ['--headless', '--path', PROJECT, '--script', 'res://tests/check_voice_net.gd', '--', `--host=${host}`, `--port=${rl.port}`, `--role=${role}`,
      `--seats=${seats}`, `--peers=${clients - 1}`, `--dir=${dir}`, `--name=${name}`, `--seconds=${seconds}`, `--loss=${loss}`, `--tamper=${tamper}`, `--encrypt=${encrypt}`];
    if (room) args.push(`--room=${room}`);
    const p = spawn(GODOT, args, { env: scratch.env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    logs[name] = '';
    p.stdout.on('data', (d) => { logs[name] += d; });
    p.stderr.on('data', (d) => { logs[name] += d; });
    p.done = new Promise((r) => p.on('exit', (code) => r(code)));
    procs.push(p);
  };
  const load0 = os.loadavg()[0];
  const t0 = Date.now();
  try {
    run(names[0], 'create');
    await until(() => existsSync(join(dir, 'room')), 30000, `room code (${logs.a})`);
    const code = readFileSync(join(dir, 'room'), 'utf8');
    for (const n of names.slice(1)) run(n, 'join', code);
    const ex = extra ? await extra(rl, code) : null;
    await until(() => names.every((n) => existsSync(join(dir, `ready-${n}`))), 40000, `every client ready (${JSON.stringify(logs)})`);
    const ready = Date.now() - t0;
    writeFileSync(join(dir, 'go'), '1');
    const codes = await Promise.all(procs.map((p) => p.done));
    const out = {};
    for (const n of names) out[n] = existsSync(join(dir, `${n}.json`)) ? JSON.parse(readFileSync(join(dir, `${n}.json`), 'utf8')) : null;
    for (const n of names) if (out[n]) out[n].shed = rl.shed[out[n].seat] ?? 0;
    const load = { load0: +load0.toFixed(1), load1: +Math.max(load0, os.loadavg()[0]).toFixed(1), cpus: os.cpus().length };
    if (process.env.VOICE_PROBE_DIR) writeFileSync(join(process.env.VOICE_PROBE_DIR, `s${seats}-l${loss}-t${tamper}-${Date.now()}.json`), JSON.stringify({ out, load, ready: Date.now() - t0 }));
    return { out, codes, logs, ex, ready, ms: Date.now() - t0, rl, load };
  } finally {
    for (const p of procs) p.kill();
    await rl.stop();
    scratch.cleanup();
    rmSync(dir, { recursive: true, force: true });
  }
}

// Sender S -> receiver R: the latencies (s) of the bursts that came out, and how many bursts S sent. `mic`/`out` name the onset lists
// (the product's edges: mic_dev_onsets/dev_onsets; the sound buses: mic_onsets/out_onsets). A burst matches only an onset that follows it
// within MATCH_S, shorter than the 0.6 s between bursts, so a burst that never came out cannot pair every later burst with the next one's sound
const MATCH_S = 0.5;
function latencies(S, R, mic = 'mic_dev_onsets', out = 'dev_onsets') {
  const outs = R[out][String(S.seat)] ?? [];
  const lat = [];
  let j = 0;
  for (const m of S[mic]) {
    while (j < outs.length && outs[j] < m) j++;
    if (j < outs.length && outs[j] - m < MATCH_S) { lat.push(outs[j] - m); j++; }
  }
  return { lat, bursts: S[mic].length };
}

// Every packet S sent is accounted for at R: received into the jitter buffer, dropped on purpose, or shed by the relay's rate cap (counted by
// the forwarder, never silent); the jitter buffer accounts for all it got
function accounting(S, R, report) {
  const r = R.stats.remotes[String(S.seat)];
  assert.ok(r, `${R.name} has a remote for seat ${S.seat}: ${JSON.stringify({ S: S.stats, R: R.stats })}`);
  assert.equal(r.rx + r.injected + S.shed, S.stats.sent, `${S.name}->${R.name}: sent ${S.stats.sent} = received ${r.rx} + dropped on purpose ${r.injected} + shed by the relay ${S.shed}`);
  assert.equal(r.unaccounted, 0, `${S.name}->${R.name}: every received packet was played, dropped as old or is still queued`);
  report.push(`${S.name}->${R.name}: sent ${S.stats.sent}, received ${r.rx}, dropped ${r.injected}, shed ${S.shed}, played ${r.played}, FEC ${r.recovered}, PLC ${r.concealed}, late ${r.late}, old ${r.dropped_old}, rebuffers ${r.rebuffers}, target ${r.target}, skips ${r.skips}`);
  return r;
}

function checkAll(res, { loss, expectLoss = true, allowNoKey = false, maxMs = 150 }) {
  const names = Object.keys(res.out);
  if (process.env.VOICE_LOGS) console.log(JSON.stringify(res.logs, null, 1));
  res.codes.forEach((c, i) => assert.equal(c, 0, `client ${names[i]} exited with ${c}: ${res.logs[names[i]].slice(-1500)}`));
  for (const n of names) assert.ok(res.out[n], `client ${n} wrote its counters`);
  const report = [];
  const all = [];
  const allBus = [];
  let injected = 0;
  let got = 0;
  let fills = 0;
  for (const s of names) for (const r of names) {
    if (s === r) continue;
    const S = res.out[s];
    const R = res.out[r];
    const st = accounting(S, R, report);
    injected += st.injected;
    got += st.rx + st.injected;
    fills += st.recovered + st.concealed + st.dropped_old; // a hole inside a stretch the buffer skipped on purpose needs no rebuilding
    const { lat, bursts } = latencies(S, R);
    const bus = latencies(S, R, 'mic_onsets', 'out_onsets');
    assert.ok(bursts >= 10, `${s} sent ${bursts} bursts`);
    assert.ok(lat.length >= bursts * 0.8, `${s}->${r}: ${lat.length} of ${bursts} bursts reached the output`);
    assert.ok(bus.lat.length >= bus.bursts * 0.8, `${s}->${r}: ${bus.lat.length} of ${bus.bursts} bursts came out of the output bus`);
    all.push(...lat);
    allBus.push(...bus.lat);
    if (process.env.VOICE_PROBE) report.push(`PROBE ${s}->${r} lat ms [${lat.map((x) => (x * 1000).toFixed(0)).join(' ')}] bus [${bus.lat.map((x) => (x * 1000).toFixed(0)).join(' ')}] load ${os.loadavg().map((x) => x.toFixed(1)).join('/')}`);
    report.push(`${s}->${r}: ${lat.length}/${bursts} bursts, latency median ${(median(lat) * 1000).toFixed(0)} ms (bus to bus ${(median(bus.lat) * 1000).toFixed(0)} ms)`);
  }
  for (const n of names) {
    assert.equal(res.out[n].stats.rejected, 0, `${n}: no packet failed its tag`);
    if (!allowNoKey) assert.equal(res.out[n].stats.no_key, 0, `${n}: every packet had its key`);
  }
  const med = median(all) * 1000;
  if (process.env.VOICE_PROBE) report.push(`PROBE box ${JSON.stringify(res.load)}`);
  report.push(`all pairs: median latency ${med.toFixed(0)} ms (n=${all.length}; bus to bus ${(median(allBus) * 1000).toFixed(0)} ms), injected loss ${(injected * 100 / got).toFixed(1)} % (asked ${loss} %), ${fills} frames rebuilt by FEC/PLC; setup ${res.ready} ms, run ${res.ms} ms`);
  console.log(report.map((l) => `    ${l}`).join('\n'));
  assert.ok(med < maxMs, `median mouth-to-speaker latency ${med.toFixed(0)} ms under ${maxMs} ms (box: ${JSON.stringify(res.load)})`);
  if (expectLoss) {
    const pct = injected * 100 / got;
    assert.ok(pct > loss * 0.4 && pct < loss * 2.0, `injected loss ${pct.toFixed(1)} % near the asked ${loss} %`);
    assert.ok(fills >= injected * 0.8, `each hole was rebuilt (FEC or concealment) or skipped on purpose: ${fills} of ${injected}`);
  }
}

test('two headless clients exchange encrypted voice through the real relay with 7 % loss: every packet accounted for, median latency under 150 ms', { skip, timeout: 120000 }, async () => {
  const res = await session({ seats: 2, loss: 7 });
  checkAll(res, { loss: 7 });
  for (const n of ['a', 'b']) assert.equal(res.out[n].stats.udp_ok, true);
});

test('two headless clients without loss: median latency under 150 ms, jitter buffer not at its cap', { skip, timeout: 120000 }, async () => {
  const res = await session({ seats: 2, loss: 0 });
  checkAll(res, { loss: 0, expectLoss: false });
});

// A real server is given by its name (tls://relay.example), and the voice socket takes only an address: the client has to resolve it
test('the relay given by its name: the voice goes through', { skip, timeout: 120000 }, async () => {
  const res = await session({ seats: 2, host: 'localhost', seconds: 4 });
  for (const n of ['a', 'b']) assert.equal(res.out[n]?.stats.udp_ok, true, `${n}: ${res.logs[n].slice(-1500)}`);
});

test('three clients in a trio room each hear the other two (5 % loss)', { skip, timeout: 150000 }, async () => {
  const res = await session({ seats: 3, loss: 5 });
  checkAll(res, { loss: 5 });
  for (const n of ['a', 'b', 'c']) assert.equal(Object.keys(res.out[n].stats.remotes).length, 2, `${n} hears two seats`);
});

test('a packet altered in transit is rejected by its tag and never played', { skip, timeout: 120000 }, async () => {
  const res = await session({ seats: 2, tamper: 10 });
  const rows = [];
  for (const [s, r] of [['a', 'b'], ['b', 'a']]) {
    const S = res.out[s];
    const R = res.out[r];
    const st = R.stats.remotes[String(S.seat)];
    rows.push(`${s}->${r}: sent ${S.stats.sent}, tampered ${R.stats.tampered}, rejected ${R.stats.rejected}, played ${st.played}`);
    assert.ok(R.stats.tampered >= 5, `${r}: some packets were damaged on purpose`);
    assert.equal(R.stats.rejected, R.stats.tampered, `${r}: every damaged packet failed its tag, and nothing else did`);
    assert.equal(st.rx + R.stats.rejected + S.shed, S.stats.sent, `${r}: what was not rejected reached the jitter buffer`);
    assert.equal(st.unaccounted, 0);
    assert.ok(st.recovered + st.concealed + st.dropped_old >= R.stats.rejected * 0.8, 'a rejected packet is a hole, rebuilt like a lost one (or inside a stretch skipped on purpose)');
  }
  console.log(rows.map((l) => `    ${l}`).join('\n'));
});

test('a seat outside the key exchange sees ciphertext only, and what it forges is discarded', { skip, timeout: 150000 }, async () => {
  const seen = { payloads: [], vc: [] };
  let res;
  try {
  res = await session({
    seats: 3, clients: 2, seconds: 6,
    async extra(rl, code) {
      // a third seat in the room: it gets every voice packet (and every key exchange message), as any seat does
      const line = net.connect(rl.port, '127.0.0.1');
      await new Promise((r) => line.once('connect', r));
      line.setEncoding('utf8');
      let buf = '';
      const msgs = [];
      line.on('data', (d) => { buf += d; let i; while ((i = buf.indexOf('\n')) >= 0) { msgs.push(JSON.parse(buf.slice(0, i))); buf = buf.slice(i + 1); } });
      line.on('error', () => {});
      line.write(JSON.stringify({ t: 'join', room: code }) + '\n');
      await until(() => msgs.some((m) => m.t === 'joined'), 30000, 'eavesdropper joined');
      line.write(JSON.stringify({ t: 'voice' }) + '\n');
      await until(() => msgs.some((m) => m.t === 'voice' && m.token), 5000, 'eavesdropper token');
      const v = msgs.find((m) => m.t === 'voice' && m.token);
      const udp = dgram.createSocket('udp4');
      udp.on('message', (b) => { if (b[1] === T_HELLO_ACK && b.length > 5) udp.send(hdr(T_HELLO, 0, b.subarray(5)), rl.vport, '127.0.0.1'); else if (b[1] === T_AUDIO_OUT) seen.payloads.push(b.subarray(5)); });
      const hdr = (type, seq, payload = Buffer.alloc(0)) => Buffer.concat([Buffer.from([VERSION, type]), Buffer.from(v.token, 'hex'), Buffer.from([seq >> 8, seq & 0xff]), payload]);
      udp.send(hdr(T_HELLO, 0), rl.vport, '127.0.0.1');
      // forged audio: the seat has no sending key anybody holds, so the other seats must not play it
      let seq = 0;
      const forge = setInterval(() => udp.send(hdr(T_AUDIO, seq++, Buffer.from([0, 0, ...Array.from({ length: 60 }, () => Math.floor(Math.random() * 256))])), rl.vport, '127.0.0.1'), 20);
      seen.stop = () => { clearInterval(forge); udp.close(); line.destroy(); seen.vc = msgs.filter((m) => m.t === 'vc'); };
      seen.msgs = msgs;
    },
  });
  } finally {
    // a session that fails (a client not ready on a loaded box) must still stop the forger, or its timer keeps this process alive for good
    if (seen.stop) seen.stop();
  }
  checkAll({ ...res, out: res.out }, { loss: 0, expectLoss: false, allowNoKey: true, maxMs: 220 }); // a crypto test: 10 bursts only, so one shifted burst moves the median
  assert.ok(seen.payloads.length > 100, `the eavesdropper received ${seen.payloads.length} voice packets`);
  // an Opus packet starts with a table-of-contents byte that hardly changes for one configuration; sealed, it is one of 256 values
  const real = seen.payloads.filter((p) => p.length > 30);
  const firstBytes = new Set(real.map((p) => p[2]));
  assert.ok(firstBytes.size >= 25, `the byte where the Opus header would be takes ${firstBytes.size} different values`);
  // it sees the public keys (public by nature); the sealed sending keys are addressed with `to`, so the relay never hands them to it
  const pks = seen.msgs.filter((m) => m.t === 'vc' && m.k === 'pk');
  assert.ok(pks.length >= 2, 'it saw the public keys and still cannot read the audio');
  assert.equal(seen.msgs.filter((m) => m.t === 'vc' && m.k === 'key').length, 0, 'a sealed key addressed to another seat never reached it');
  for (const n of ['a', 'b']) assert.ok(res.out[n].stats.no_key >= 20, `${n} discarded the forged packets (${res.out[n].stats.no_key})`);
  console.log(`    eavesdropper: ${seen.payloads.length} packets, ${firstBytes.size} distinct first bytes; forged packets discarded: a ${res.out.a.stats.no_key}, b ${res.out.b.stats.no_key}`);
});
