// SPDX-License-Identifier: GPL-3.0-or-later

// Back with the same partner and no code, end to end on a real ROM (project/tests/check_online_return.gd): two apps and the real relay
// (server/index.mjs, restarted half way so that it forgets the room), behind a proxy that can act as an older relay or a full room.
//   flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/online-return.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts, freePort } from '../harness/lib/platform.mjs';
import { findRom, readRoms } from '../tools/story-lib.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const rom = existsSync(GODOT) ? findRom(readRoms().find((r) => r.id === 'bpee')) : null;

async function startRelay(port) {
  const child = spawn(process.execPath, [join(ROOT, 'server', 'index.mjs'), String(port)], { env: { ...process.env, VOICE: 'off', HOST: '127.0.0.1' }, stdio: ['ignore', 'pipe', 'pipe'] });
  await new Promise((ok, bad) => {
    const t = setTimeout(() => bad(new Error('relay did not start')), 10000);
    child.stdout.on('data', (d) => { if (String(d).includes('listening')) { clearTimeout(t); ok(); } });
    child.on('exit', (c) => bad(new Error(`relay exited ${c}`)));
  });
  return child;
}

// Line by line between the apps and the relay. state.mode: 'new' passes everything; 'old' is a relay with no pair keys (meet:
// not_in_room, no `ga` in joined, pairkey forwarded to the partner as it came); 'full' answers meet with room_full.
function startProxy(target, state) {
  const sockets = new Set();
  const lines = (from, each) => {
    let rest = '';
    from.setEncoding('utf8');
    from.on('data', (d) => { const p = (rest + d).split('\n'); rest = p.pop(); p.forEach(each); });
  };
  const server = net.createServer((c) => {
    const u = net.connect(target, '127.0.0.1');
    sockets.add(c); sockets.add(u);
    lines(c, (line) => {
      let m = {};
      try { m = JSON.parse(line); } catch { /* passed on as it is */ }
      if (m.t === 'meet') {
        state.meets[state.mode] += 1;
        if (state.mode !== 'new') return c.write(`${JSON.stringify({ t: 'error', code: state.mode === 'old' ? 'not_in_room' : 'room_full', msg: 'x' })}\n`);
      }
      if (m.t === 'pairkey' && state.mode === 'old') return u.write(`${line.replace('"pairkey"', '"xpairkey"')}\n`);
      if (state.mode === 'old' && m.ga) return u.write(`${JSON.stringify({ ...m, ga: undefined })}\n`);
      return u.write(`${line}\n`);
    });
    lines(u, (line) => {
      let m = {};
      try { m = JSON.parse(line); } catch { /* passed on as it is */ }
      if (m.t === 'pairkey' && typeof m.k === 'string') state.keys.add(m.k);
      if (typeof m.vk === 'string') state.seats.add(m.vk);
      c.write(`${line.replace('"xpairkey"', '"pairkey"')}\n`);
    });
    c.on('close', () => u.destroy()); u.on('close', () => c.destroy());
    c.on('error', () => u.destroy()); u.on('error', () => c.destroy());
  });
  const drop = () => { for (const s of sockets) s.destroy(); sockets.clear(); };
  return new Promise((ok) => server.listen(0, '127.0.0.1', () => ok({ port: server.address().port, drop, close: () => { server.close(); drop(); } })));
}

const filesUnder = (dir) => readdirSync(dir, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? filesUnder(join(dir, e.name)) : [join(dir, e.name)]));

test('two apps play, the relay forgets the room, Play again on both: one room, no code (check_online_return.gd)', { skip: !existsSync(GODOT) ? 'no Godot' : !rom && 'no BPEE dump', timeout: 900000 }, async () => {
  const scratch = scratchEnv('oret');
  const root = dirname(scratch.env.COOP_PORTAL_CFG);
  const ctl = join(root, 'ctl');
  mkdirSync(ctl);
  const port = freePort();
  let relay = await startRelay(port);
  const state = { mode: 'new', keys: new Set(), seats: new Set(), meets: { new: 0, old: 0, full: 0 } };
  const proxy = await startProxy(port, state);
  let next = 1;
  let busy = false;
  const poll = setInterval(async () => {
    const cmd = join(ctl, `cmd-${next}`);
    if (busy || !existsSync(cmd)) return;
    busy = true;
    const what = readFileSync(cmd, 'utf8');
    if (what === 'restart') {
      const gone = new Promise((ok) => relay.on('exit', ok));
      relay.kill('SIGKILL');
      await gone;
      proxy.drop();
      relay = await startRelay(port);
    } else state.mode = what;
    writeFileSync(join(ctl, 'tmp'), '');
    renameSync(join(ctl, 'tmp'), join(ctl, `ack-${next}`));
    next += 1;
    busy = false;
  }, 100);
  try {
    const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(root, 'roms') };
    delete env.COOP_PORTAL_CFG;
    mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
    if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { timeout: 180000 });
    const r = await new Promise((ok) => {
      const child = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_online_return.gd', '--', `--rom=${rom}`, `--server=127.0.0.1:${proxy.port}`, `--ctl=${ctl}`], { env, stdio: ['ignore', 'pipe', 'pipe'] });
      let text = '';
      child.stdout.on('data', (d) => { text += d; });
      child.stderr.on('data', (d) => { text += d; });
      const t = setTimeout(() => child.kill('SIGKILL'), 600000);
      child.on('close', (status) => { clearTimeout(t); ok({ status, text }); });
    });
    const out = r.text.split('\n').filter((l) => l.startsWith('ONLINEO '));
    const tail = () => [...out, r.text.slice(-2500)].join('\n');
    assert.ok(!/SCRIPT ERROR|Parse Error/.test(r.text), r.text.slice(-2500));
    assert.deepEqual(out.filter((l) => /=FAIL/.test(l)), [], tail());
    assert.ok(out.some((l) => l.startsWith('ONLINEO done failed=0')), tail());
    assert.equal(r.status, 0, tail());
    // a room that says it is full is asked FULL_TRIES times more (the seat may be this game's own old one), and then never again
    const again = Number(/^M\.FULL_TRIES = (\d+)/m.exec(readFileSync(join(ROOT, 'lua', 'lib', 'coop', 'common.lua'), 'utf8'))[1]);
    assert.deepEqual(state.meets, { new: 2, old: 1, full: 1 + again }, 'one meet per Play again, and only a full room is asked again');
    assert.equal(state.keys.size, 1, 'one key for the pair');
    const secrets = [...state.keys, ...state.seats];
    assert.ok(secrets.every((s) => !r.text.includes(s)), 'a key or a seat secret reached the output');
    const holders = filesUnder(root).filter((f) => { const b = readFileSync(f); return [...state.keys].some((k) => b.includes(k)); });
    assert.ok(holders.length > 0 && holders.every((f) => f.endsWith('portal.cfg')), `the key is in: ${holders.join(', ')}`);
  } finally { clearInterval(poll); proxy.close(); relay.kill('SIGKILL'); scratch.cleanup(); }
});
