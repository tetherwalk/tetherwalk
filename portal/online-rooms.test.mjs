// SPDX-License-Identifier: GPL-3.0-or-later

// The ONLINE rooms of the lobby, end to end on real ROMs of every family (check_online_rooms.gd): "Create a room", the code the host shows, "Join",
// both games load and link, a walk and a joint save, the guest dropping and rejoining the same room, a wrong code and a full room refused with their
// dialogs. Against the REAL relay (server/index.mjs, a child process of this test) through a wall-clock latency proxy (ONLINE_LAT=one-way ms, ONLINE_JIT=jitter).
// ONLINE_TLS=1 puts the loopback TLS front (loopback-tls.mjs) before the proxy and gives the app a tls:// address, as a real server has.
// ONLINE_FAMILIES=bpee,bpre,rr41 picks families; ONLINE_PROFILES=0,80/30,150/60 picks the network (default 0 and 80/30). One family at a time under the Godot lock:
//   ONLINE_FAMILIES=bpee flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/online-rooms.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts, freePort } from '../harness/lib/platform.mjs';
import { findRom, readRoms } from '../tools/story-lib.mjs';
import { hacksDir } from '../tools/report-load.mjs';
import { startFront } from './loopback-tls.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const EMERALD = readRoms().find((r) => r.id === 'bpee');
const FIRERED = { gameCode: 'BPRE', revision: 0, sha1: '41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc' };
const FAMILIES = {
  bpee: { base: EMERALD },
  bpre: { base: FIRERED },
  rr41: { base: FIRERED, hack: { dir: 'radical-red-4.1', ext: 'ups' } },
};
const only = (process.env.ONLINE_FAMILIES || '').split(',').filter(Boolean);
const PROFILES = (process.env.ONLINE_PROFILES || '0,80/30').split(',').map((p) => { const [lat, jit] = p.split('/').map(Number); return { lat: lat || 0, jit: jit || 0 }; });

function patchOf(h) {
  const dir = join(hacksDir(), h.dir);
  const f = existsSync(dir) ? readdirSync(dir).find((x) => x.toLowerCase().endsWith(`.${h.ext}`)) : null;
  return f ? join(dir, f) : '';
}

// The relay under test: the real index.mjs on its own port (the hardening limits at their defaults; loopback is exempt from the per-IP caps).
async function startRelay() {
  // ONLINE_RELAY_PORT=<port>: use an already running relay on 127.0.0.1 instead of a child process.
  if (process.env.ONLINE_RELAY_PORT) return { port: Number(process.env.ONLINE_RELAY_PORT), child: { kill() {} } };
  const port = freePort();
  const child = spawn(process.execPath, [join(ROOT, 'server', 'index.mjs'), String(port)], { env: { ...process.env, VOICE: 'off', HOST: '127.0.0.1' }, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  await new Promise((ok, bad) => {
    const t = setTimeout(() => bad(new Error('relay did not start')), 10000);
    child.stdout.on('data', (d) => { if (String(d).includes('listening')) { clearTimeout(t); ok(); } });
    child.on('exit', (c) => bad(new Error(`relay exited ${c}`)));
  });
  return { port, child };
}

// A TCP proxy that holds every chunk for lat +- jit ms of REAL time in each direction, keeping the order (the portal has no network simulation of its own).
function startProxy(target, lat, jit) {
  const sockets = new Set();
  const server = net.createServer((c) => {
    const u = net.connect(target, '127.0.0.1');
    sockets.add(c); sockets.add(u);
    c.setNoDelay(true); u.setNoDelay(true);
    const pipe = (from, to) => {
      let last = 0;
      const held = []; // two timers due in the same millisecond may fire in either order: each one sends the oldest chunk held
      from.on('data', (d) => {
        const due = Math.max(last, Date.now() + Math.max(0, lat + (Math.random() * 2 - 1) * jit));
        last = due;
        held.push(d);
        setTimeout(() => { const next = held.shift(); if (!to.destroyed) to.write(next); }, Math.max(0, due - Date.now()));
      });
      from.on('close', () => setTimeout(() => to.destroy(), lat + jit + 5));
      from.on('error', () => to.destroy());
    };
    pipe(c, u); pipe(u, c);
  });
  return new Promise((ok) => server.listen(0, '127.0.0.1', () => ok({ port: server.address().port, close: () => { server.close(); for (const s of sockets) s.destroy(); } })));
}

function runGodot(args, env, ms) {
  return new Promise((ok) => {
    const child = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_online_rooms.gd', '--', ...args], { env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '';
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { out += d; });
    const t = setTimeout(() => child.kill('SIGKILL'), ms);
    child.on('close', (status) => { clearTimeout(t); ok({ status, text: out }); });
  });
}

for (const [fam, def] of Object.entries(FAMILIES)) {
  if (only.length && !only.includes(fam)) continue;
  const base = existsSync(GODOT) ? findRom(def.base) : null;
  const patch = def.hack ? patchOf(def.hack) : '';
  const local = join(ROOT, `.local-${fam}`);
  const sav = join(local, 'bl4', 'solo.sav');
  const skip = !existsSync(GODOT) ? 'no Godot' : !base ? `no ${def.base.gameCode} dump` : def.hack && !patch ? 'no patch' : !existsSync(sav) && !existsSync(join(local, 'states', 'littleroot.ss0')) ? `no seed save for ${fam}` : false;
  for (const prof of PROFILES) {
    const label = prof.lat ? `${prof.lat}/${prof.jit} ms` : '0 ms';
    test(`${fam} at ${label}: create a room, join by its code, walk, joint save, drop and rejoin, wrong code, full room (check_online_rooms.gd)`, { skip, timeout: 1500000 }, async () => {
      const scratch = scratchEnv('fe5o');
      const relay = await startRelay();
      const proxy = await startProxy(relay.port, prof.lat, prof.jit);
      const front = process.env.ONLINE_TLS ? await startFront(proxy.port) : null;
      try {
        const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
        delete env.COOP_PORTAL_CFG;
        if (front) env.ONLINE_CA = front.ca;
        mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
        if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
        if (!existsSync(sav)) {
          const bench = spawnSync('node', ['harness/run.mjs', 'play-alone-seed-game'], { cwd: ROOT, encoding: 'utf8', timeout: 400000, windowsHide: true, env: { ...process.env, COOP_LOCAL: local, COOP_ROM: base, ...(patch ? { COOP_PATCH: patch } : {}) } });
          assert.ok(bench.status === 0 && existsSync(sav), `play-alone-seed-game: ${bench.stdout.slice(-1500)}`);
        }
        const extra = patch ? [`--patch=${patch}`, `--id=${def.hack.dir}`] : [];
        const t0 = Date.now();
        const r = await runGodot([`--rom=${base}`, `--sav=${sav}`, `--server=${front ? front.address : `127.0.0.1:${proxy.port}`}`, ...extra], env, 1400000);
        console.log(`ONLINE ${fam} ${label}: ${((Date.now() - t0) / 1000).toFixed(0)} s`);
        // ONLINE_ROOMS_DUMP=1 prints the check's ONLINEO/ONLINEP lines even when the case passes (to see the notes of a retry)
        if (process.env.ONLINE_ROOMS_DUMP) console.log(r.text.split('\n').filter((l) => /^ONLINE[OP] /.test(l)).join('\n'));
        const lines = r.text.split('\n').filter((l) => l.startsWith('ONLINEO '));
        assert.ok(!/SCRIPT ERROR|Parse Error/.test(r.text), r.text.slice(-2500));
        assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], r.text.slice(-2500));
        for (const row of ['entry_hidden_by_the_flag', 'entry_shown_with_the_flag', 'host_in_a_new_room', 'the_room_page_shows_the_code', 'guest_joined_the_code_s_room', 'guest_frames_advance', 'both_reach_the_overworld',
          'host_walk_moves_the_player', 'guest_sees_the_walk_through_the_relay', 'joint_save_landed_in_both_games', 'guest_back_in_the_same_room', 'guest_rejoined_the_room_by_the_code',
          'wrong_code_is_refused_with_its_dialog', 'full_room_is_refused_with_its_dialog', 'the_pair_is_untouched_by_the_refusals', 'pair_still_frames_after_the_refusals', 'quit_both_released_the_locks'])
          assert.ok(lines.some((l) => l.startsWith(`ONLINEO ${row}=ok`)), `${row}: ${r.text.slice(-2500)}`);
        assert.ok(lines.some((l) => l.startsWith('ONLINEO done failed=0')), r.text.slice(-2500));
        assert.equal(r.status, 0, r.text.slice(-1500));
      } finally { front?.close(); proxy.close(); relay.child.kill('SIGKILL'); scratch.cleanup(); }
    });
  }
}
