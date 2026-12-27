// SPDX-License-Identifier: GPL-3.0-or-later

// Online rooms between TWO COPIES of the app, start to end (project/tests/check_online_friends.gd): each is its own Godot process with its own
// configuration folder, on a real ROM, with the real relay (server/index.mjs) on a free port behind a TLS front made here (certificates from
// openssl, removed afterwards). The front keeps every byte that crosses it, so a test can show what never leaves a device.
// Needs Godot, a BPEE dump, openssl and, for the joint save, a seed save (.local-bpee/bl4/solo.sav or the bench, as online-rooms.test.mjs).
//   flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/online-friends.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import net from 'node:net';
import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts, freePort } from '../harness/lib/platform.mjs';
import { findRom, readRoms } from '../tools/story-lib.mjs';
import { opensslHere, tlsFront } from './loopback-tls.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const rom = existsSync(GODOT) ? findRom(readRoms().find((r) => r.id === 'bpee')) : null;
const SEED = join(ROOT, '.local-bpee', 'bl4', 'solo.sav');
const windows = process.platform === 'win32';
const skip = !existsSync(GODOT) ? 'no Godot' : !rom ? 'no BPEE dump' : !opensslHere ? 'no openssl' : !existsSync(SEED) ? 'no seed save (.local-bpee/bl4/solo.sav)' : false;

// the names each player gives the other: unlike anything the game or the protocol could send
const HOST_CALLS = 'Zorblat';
const GUEST_CALLS = 'Quimbly';

// Two apps, a relay and its front. `restart()` gives the relay a fresh memory, as days later: every room is gone.
async function world(relayEnv = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'friends-check-'));
  const ctl = join(dir, 'ctl');
  mkdirSync(ctl);
  const adminSocket = join(dir, 'admin.sock');
  const relayPort = freePort();
  const wire = []; // every chunk, both ways
  let said = '';
  let relay = null;
  const start = async () => {
    const env = { ...process.env, VOICE: 'off', HOST: '127.0.0.1', ...(windows ? {} : { ADMIN_SOCKET: adminSocket }), ...relayEnv };
    relay = spawn(process.execPath, [join(ROOT, 'server', 'index.mjs'), String(relayPort)], { env, stdio: ['ignore', 'pipe', 'pipe'] });
    relay.stderr.on('data', (d) => { said += d; });
    await new Promise((ok, bad) => {
      const t = setTimeout(() => bad(new Error('relay did not start')), 10000);
      relay.stdout.on('data', (d) => { said += d; if (String(d).includes('listening')) { clearTimeout(t); ok(); } });
      relay.on('exit', (c) => bad(new Error(`relay exited ${c}`)));
    });
  };
  const stop = async () => {
    if (relay === null) return;
    const gone = new Promise((ok) => relay.on('exit', ok));
    relay.kill('SIGKILL');
    await gone;
    relay = null;
  };
  const sockets = new Set();
  const pipe = (s) => {
    const u = net.connect(relayPort, '127.0.0.1');
    sockets.add(s); sockets.add(u);
    for (const [from, to] of [[s, u], [u, s]]) {
      from.on('data', (d) => { wire.push(d); to.write(d); });
      from.on('error', () => from.destroy());
      from.on('close', () => to.destroy());
    }
  };
  const front = await tlsFront(dir, pipe);
  const port = front.port;
  await start();
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });

  const apps = {};
  const children = new Set();
  for (const name of ['host', 'guest']) {
    const scratch = scratchEnv(`friends-${name}`);
    const home = dirname(scratch.env.COOP_PORTAL_CFG);
    const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(home, 'roms'), FRIENDS_CTL: ctl, FRIENDS_CA: front.ca };
    delete env.COOP_SERVER;
    mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
    apps[name] = { env, home, cleanup: scratch.cleanup };
  }
  // one start of one app: `link` is its only argument after "--", as the system's link handler gives it
  const run = (name, vars, link) => {
    const env = { ...apps[name].env, FRIENDS_DO: name, ...vars };
    const args = ['--headless', '--path', PROJECT, '--script', 'res://tests/check_online_friends.gd', ...(link ? ['--', link] : [])];
    return new Promise((ok) => {
      const child = spawn(GODOT, args, { env, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
      children.add(child);
      let text = '';
      child.stdout.on('data', (d) => { text += d; });
      child.stderr.on('data', (d) => { text += d; });
      const t = setTimeout(() => child.kill('SIGKILL'), 400000);
      child.on('close', (status) => {
        clearTimeout(t);
        children.delete(child);
        const lines = text.split('\n').filter((l) => /^(ONLINEO|FRIENDS) /.test(l));
        const value = (key) => lines.find((l) => l.startsWith(`FRIENDS ${key}=`))?.slice(`FRIENDS ${key}=`.length);
        ok({ name, status, text, lines, value });
      });
    });
  };
  const check = (r) => {
    const tail = () => [r.name, ...r.lines, r.text.slice(-2500)].join('\n');
    assert.ok(!/SCRIPT ERROR|Parse Error/.test(r.text), tail());
    assert.deepEqual(r.lines.filter((l) => /=FAIL/.test(l)), [], tail());
    assert.ok(r.lines.some((l) => l.startsWith('ONLINEO done failed=0')), tail());
    assert.equal(r.status, 0, tail());
    return r;
  };
  const file = async (name, app) => {
    const path = join(ctl, name);
    let over = false;
    app.then(() => { over = true; });
    for (const end = Date.now() + 200000; !existsSync(path); await new Promise((ok) => setTimeout(ok, 100))) {
      if (over || Date.now() > end) { check(await app); assert.fail(`no ${name}`); }
    }
    return readFileSync(path, 'utf8');
  };
  // both copies from nothing: the ROM added, the online rooms switched on. Only the host is told the server: the guest learns it from the link.
  const setup = async () => {
    check(await run('host', { FRIENDS_DO: 'setup', FRIENDS_ROM: rom, FRIENDS_SERVER: `tls://localhost:${port}`, FRIENDS_SAV: SEED }));
    check(await run('guest', { FRIENDS_DO: 'setup', FRIENDS_ROM: rom, FRIENDS_SAV: SEED }));
  };
  // one meeting: the host first, then the guest once the host has a room
  const meet = async (round, how, vars = {}) => {
    const h = run('host', { FRIENDS_ROUND: round, FRIENDS_HOW: how, ...vars.both, ...vars.host });
    let link = null;
    if (how === 'code') {
      const web = await file(`${round}-link`, h); // the website's link; its page hands the same payload to the app
      assert.match(web, /^https:\/\/tetherwalk\.com\/join#v=1&/);
      link = web.replace('https://tetherwalk.com/join#', 'tetherwalk://join#');
    } else await file(`${round}-waiting`, h);
    const g = run('guest', { FRIENDS_ROUND: round, FRIENDS_HOW: how, ...vars.both, ...vars.guest }, link);
    if (vars.during) await vars.during({ host: h, guest: g });
    const [host, guest] = await Promise.all([h, g]);
    check(host); check(guest);
    assert.equal(host.value('room'), guest.value('room'), 'one room');
    return { host, guest, link };
  };
  const cleanup = async () => {
    for (const c of children) c.kill('SIGKILL');
    for (const s of sockets) s.destroy();
    front.close();
    await stop();
    for (const a of Object.values(apps)) a.cleanup();
    rmSync(dir, { recursive: true, force: true });
  };
  // every file of an app's folder, as one string
  const folder = (name) => readdirSync(apps[name].home, { recursive: true, withFileTypes: true })
    .filter((e) => e.isFile() && !/\.gba$/i.test(e.name)).map((e) => readFileSync(join(e.parentPath, e.name), 'latin1')).join('\n');
  // a later start of the guest's app alone, with a code typed
  const alone = async (vars) => check(await run('guest', vars));
  return {
    port, setup, meet, alone, file, folder, cleanup,
    close: (room) => {
      const r = spawnSync(process.execPath, [join(ROOT, 'server', 'admin.mjs'), 'close', room], { env: { ...process.env, ADMIN_SOCKET: adminSocket }, encoding: 'utf8' });
      assert.equal(r.status, 0, r.stdout + r.stderr);
    },
    restart: async () => { await stop(); await start(); },
    crossed: () => Buffer.concat(wire).toString('latin1'),
    relaySaid: () => said,
  };
}

async function inWorld(body, relayEnv) {
  const w = await world(relayEnv);
  try {
    await w.setup();
    await body(w);
  } finally { await w.cleanup(); }
}

test('an invitation link opens the other app and takes the guest into the host\u2019s room', { skip, timeout: 600000 }, async () => {
  await inWorld(async (w) => {
    const { link, host, guest } = await w.meet('first', 'code');
    assert.ok(link.includes(`&s=localhost:${w.port}`), link);
    assert.equal(host.value('name'), 'Partner 1');
    assert.equal(guest.value('name'), 'Partner 1');
  });
});

test('later, with the room gone, both press Play again and are together with no code', { skip, timeout: 900000 }, async () => {
  await inWorld(async (w) => {
    const first = await w.meet('first', 'code');
    await w.restart();
    const later = await w.meet('later', 'again');
    assert.notEqual(later.host.value('room'), first.host.value('room'));
    for (const r of [later.host, later.guest]) assert.equal(r.value('entries_before'), '1');
  });
});

test('nicknames stay on their device, over restarts, Play again and a new invitation: one entry per person', { skip, timeout: 900000 }, async () => {
  await inWorld(async (w) => {
    const joint = { FRIENDS_SAVE: '1' };
    await w.meet('first', 'code', { both: joint, host: { FRIENDS_NICK: HOST_CALLS }, guest: { FRIENDS_NICK: GUEST_CALLS } });
    const kept = { host: { FRIENDS_EXPECT: HOST_CALLS }, guest: { FRIENDS_EXPECT: GUEST_CALLS } };
    await w.restart();
    await w.meet('again', 'again', kept);
    await w.restart();
    // the same two save files, met through a new room and its link instead of "Play again"
    const anew = await w.meet('anew', 'code', { both: joint, ...kept });
    assert.equal(anew.host.value('name'), HOST_CALLS);
    assert.equal(anew.guest.value('name'), GUEST_CALLS);

    const crossed = w.crossed();
    assert.ok(crossed.includes(anew.host.value('room')), 'the front saw the traffic');
    assert.ok(w.folder('host').includes(HOST_CALLS) && w.folder('guest').includes(GUEST_CALLS), 'each device keeps its own');
    for (const [what, text] of [['the wire', crossed], ['the relay\u2019s log', w.relaySaid()]]) {
      assert.ok(!text.includes(HOST_CALLS) && !text.includes(GUEST_CALLS), `a nickname is in ${what}`);
    }
    assert.ok(!w.folder('guest').includes(HOST_CALLS), 'the host\u2019s name for the guest reached the guest');
    assert.ok(!w.folder('host').includes(GUEST_CALLS), 'the guest\u2019s name for the host reached the host');
  });
});

test('a guest blocks the host: out of the room, refused by code after a restart, and out again of a new room of that saved game', { skip, timeout: 900000 }, async () => {
  await inWorld(async (w) => {
    const first = await w.meet('first', 'code', { both: { FRIENDS_SAVE: '1', FRIENDS_BLOCK: 'guest' } });
    const code = first.host.value('room');
    // the same saved game in a new room (the old one is gone): the code is new, the game is not
    await w.restart();
    await w.meet('anew', 'code', { both: { FRIENDS_SHUNNED: '1' } });
    await w.alone({ FRIENDS_HOW: 'refused', FRIENDS_CODE: code, FRIENDS_SERVER: `tls://localhost:${w.port}` });
  });
});

test('a host blocks the guest: the guest is removed, and the host is offered no "Play again" with them', { skip, timeout: 900000 }, async () => {
  await inWorld(async (w) => {
    await w.meet('first', 'code', { both: { FRIENDS_BLOCK: 'host' } });
  });
});

test('"Block" on a partner\u2019s row away from the room: the row goes and the code is refused, on either side', { skip, timeout: 900000 }, async () => {
  for (const who of ['host', 'guest']) {
    await inWorld(async (w) => {
      await w.meet('first', 'code', { both: { FRIENDS_SAVE: '1', FRIENDS_BLOCKROW: who } });
    });
  }
});

test('the operator closes the room: both apps say so, leave it and do not knock again', { skip: skip || (windows && 'the operator socket is a Unix socket'), timeout: 600000 }, async () => {
  await inWorld(async (w) => {
    await w.meet('first', 'code', {
      both: { FRIENDS_CLOSED: '1' },
      during: async (apps) => {
        const room = await w.file('first-host-ready', apps.host);
        await w.file('first-guest-ready', apps.guest);
        w.close(room.trim());
      },
    });
  });
});

test('a server that takes only a newer app, or no new rooms, says so in its own words and makes no room', { skip, timeout: 900000 }, async () => {
  for (const [relayEnv, title] of [[{ MIN_PROTO: '99' }, 'Update the app'], [{ MAINTENANCE: '1' }, 'The server is under maintenance']]) {
    await inWorld(async (w) => {
      await w.alone({ FRIENDS_DO: 'host', FRIENDS_HOW: 'outdated', FRIENDS_TITLE: title, FRIENDS_SERVER: `tls://localhost:${w.port}` });
    }, relayEnv);
  }
});
