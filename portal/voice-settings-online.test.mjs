// SPDX-License-Identifier: GPL-3.0-or-later

// (Voice): the voice chat's settings end to end on real ROMs of every family (check_voice_settings_online.gd): the host and the guest create and join a
// room, voice is off and sends nothing, the host turns it on in its settings (privacy text, permission, the Lua line carries the `voice` message),
// the guest too, a fake microphone is played into the host's mic bus and the guest hears it, push to talk gates what is sent, the guest's
// per-player volume reaches the remote bus, turning voice off leaves the chat, a Local game has no voice node. Against the REAL relay WITH its voice
// forwarder (server/index.mjs, a child process of this test). VOICE_SERVER=tls://HOST with VOICE_CA=FILE plays it against a test server of the home network instead; ONLINE_TLS=1 puts the loopback TLS front (loopback-tls.mjs) before the proxy (the voice still goes by UDP to the relay). ONLINE_FAMILIES=bpee,bpre,rr41 picks families; one family at a time under the Godot lock:
//   ONLINE_FAMILIES=bpee flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/voice-settings-online.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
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
const PROFILES = (process.env.ONLINE_PROFILES || '0').split(',').map((p) => { const [lat, jit] = p.split('/').map(Number); return { lat: lat || 0, jit: jit || 0 }; });

function patchOf(h) {
  const dir = join(hacksDir(), h.dir);
  const f = existsSync(dir) ? readdirSync(dir).find((x) => x.toLowerCase().endsWith(`.${h.ext}`)) : null;
  return f ? join(dir, f) : '';
}

// The relay under test: the real index.mjs on its own port (the hardening limits at their defaults; loopback is exempt from the per-IP caps).
async function startRelay() {
  const port = freePort();
  const child = spawn(process.execPath, [join(ROOT, 'server', 'index.mjs'), String(port)], { env: { ...process.env, HOST: '127.0.0.1' }, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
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
    const child = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_voice_settings_online.gd', '--', ...args], { env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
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
    test(`${fam} at ${label}: voice off, on in the settings, the guest hears, push to talk, volume, off, no voice in a Local game (check_voice_settings_online.gd)`, { skip, timeout: 1500000 }, async () => {
      const scratch = scratchEnv('fe6c');
      const relay = await startRelay();
      const proxy = await startProxy(relay.port, prof.lat, prof.jit);
      const front = process.env.ONLINE_TLS ? await startFront(proxy.port) : null;
      try {
        const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_LANG: 'en', COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
        delete env.COOP_PORTAL_CFG;
        mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
        if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
        if (!existsSync(sav)) {
          const bench = spawnSync('node', ['harness/run.mjs', 'play-alone-seed-game'], { cwd: ROOT, encoding: 'utf8', timeout: 400000, windowsHide: true, env: { ...process.env, COOP_LOCAL: local, COOP_ROM: base, ...(patch ? { COOP_PATCH: patch } : {}) } });
          assert.ok(bench.status === 0 && existsSync(sav), `play-alone-seed-game: ${bench.stdout.slice(-1500)}`);
        }
        const extra = patch ? [`--patch=${patch}`, `--id=${def.hack.dir}`] : [];
        const t0 = Date.now();
        const r = await runGodot([`--rom=${base}`, `--sav=${sav}`, `--server=${process.env.VOICE_SERVER ?? front?.address ?? `127.0.0.1:${proxy.port}`}`, ...(process.env.VOICE_CA || front ? [`--ca=${process.env.VOICE_CA ?? front.ca}`] : []), ...extra], env, 1400000);
        console.log(`VOICE ${fam} ${label}: ${((Date.now() - t0) / 1000).toFixed(0)} s`);
        if (process.env.VOICE_LOG) writeFileSync(process.env.VOICE_LOG, r.text);
        const lines = r.text.split('\n').filter((l) => l.startsWith('VOICE '));
        assert.ok(!/SCRIPT ERROR|Parse Error/.test(r.text), r.text.slice(-2500));
        assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], r.text.slice(-2500));
        for (const row of ['create_button_there', 'host_in_a_new_room', 'guest_joined_the_room', 'voice_nodes_exist_and_are_off', 'voice_off_sends_nothing', 'fallback_button_shown_while_off',
          'section_in_the_network_page_seat_1', 'privacy_text_seat_1', 'pref_on_after_the_privacy_seat_1', 'host_voice_is_on', 'guest_still_off_while_host_is_on', 'privacy_text_seat_3', 'both_on_and_keyed',
          'guest_hears_the_host_open_mic', 'host_sent_packets_open_mic', 'ptt_selected', 'ptt_up_sends_nothing', 'ptt_up_guest_gets_nothing_new', 'ptt_down_sends', 'ptt_down_guest_receives',
          'ptt_released_stops_sending', 'guest_volume_reaches_the_remote_bus', 'host_voice_off', 'guest_sees_the_host_leave_the_chat', 'guest_voice_goes_on', 'local_game_has_no_voice_node', 'quit_both_released_the_locks'])
          assert.ok(lines.some((l) => l.startsWith(`VOICE ${row}=ok`)), `${row}: ${r.text.slice(-2500)}`);
        assert.ok(lines.some((l) => l.startsWith('VOICE done failed=0')), r.text.slice(-2500));
        assert.equal(r.status, 0, r.text.slice(-1500));
      } finally { front?.close(); proxy.close(); relay.child.kill('SIGKILL'); scratch.cleanup(); }
    });
  }
}
