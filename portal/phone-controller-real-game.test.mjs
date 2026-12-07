// SPDX-License-Identifier: GPL-3.0-or-later

import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync, renameSync, copyFileSync } from 'node:fs';
import { homedir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts } from '../harness/lib/platform.mjs';
import { findRom, readRoms } from '../tools/story-lib.mjs';
import { hacksDir } from '../tools/report-load.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const EMERALD = readRoms().find((r) => r.id === 'bpee');
const FIRERED = { gameCode: 'BPRE', revision: 0, sha1: '41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc' };
// the START menu per family (decimal addresses: its action count and cursor) and gMain.callback2 (gMain + 4): the screen the game runs
const FAMILIES = {
  bpee: { base: EMERALD, act: 33781264, cnt: 33781263, cur: 33781262, cb2: 0x030022c4 },
  bpre: { base: FIRERED, act: 33779958, cnt: 33779957, cur: 33779956, cb2: 0x030030f4 },
  rr41: { base: FIRERED, act: 33779958, cnt: 33779957, cur: 33779956, cb2: 0x030030f4, hack: { dir: 'radical-red-4.1', ext: 'ups' } },
};
const only = (process.env.PHONE_FAMILIES || 'bpee,bpre').split(',').filter(Boolean);

function patchOf(h) {
  const dir = join(hacksDir(), h.dir);
  const f = existsSync(dir) ? readdirSync(dir).find((x) => x.toLowerCase().endsWith(`.${h.ext}`)) : null;
  return f ? join(dir, f) : '';
}

async function startPlaywright() {
  for (const dir of [process.env.PLAYWRIGHT_DIR, join(homedir(), '.cache', 'mods-playwright'), null].filter((d) => d !== undefined)) {
    try {
      const pw = (dir ? createRequire(join(dir, 'package.json')) : createRequire(import.meta.url))('playwright');
      const browser = await pw.chromium.launch();
      return { pw, browser };
    } catch { /* next */ }
  }
  return null;
}
const PW = await startPlaywright();
if (PW) test.after(() => PW.browser.close());

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const until = async (fn, ms = 5000, step = 40) => { const t0 = Date.now(); while (Date.now() - t0 < ms) { const v = await fn(); if (v) return v; await sleep(step); } return false; };

// the host side: Godot with the command files
class Host {
  constructor(env, args, ctl) {
    this.ctl = ctl; this.n = 0; this.log = '';
    this.proc = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_phone_controller_e2e.gd', '--', ...args, `--ctl=${ctl}`], { env, windowsHide: true });
    this.exited = new Promise((r) => this.proc.on('exit', (c) => r(c)));
    for (const s of [this.proc.stdout, this.proc.stderr]) s.on('data', (d) => { this.log += d; });
  }
  tail(n = 3000) { return this.log.slice(-n); }
  async ready(ms = 240000) { return until(() => /PHONEPAGE ready=/.test(this.log) || /SCRIPT ERROR|Parse Error|PHONEPAGE \w+_failed|PHONEPAGE rom_failed/.test(this.log), ms, 200).then(() => /PHONEPAGE ready=/.test(this.log)); }
  async rpc(cmd, ms = 120000) {
    const n = ++this.n;
    writeFileSync(join(this.ctl, `${n}.tmp`), JSON.stringify(cmd));
    renameSync(join(this.ctl, `${n}.tmp`), join(this.ctl, `${n}.cmd`));
    const res = join(this.ctl, `${n}.res`);
    const ok = await until(() => existsSync(res), ms, 50);
    assert.ok(ok, `no answer to ${JSON.stringify(cmd)}: ${this.tail()}`);
    return JSON.parse(readFileSync(res, 'utf8'));
  }
  info() { return this.rpc({ cmd: 'info' }); }
  async lua(seat, expr) { return (await this.rpc({ cmd: 'lua', seat, expr })).value; }
  async where(seat) {
    const v = await this.lua(seat, '(function() local p = coop.client.save:position(); return p and (p.group .. "," .. p.map .. "," .. p.x .. "," .. p.y) or "none" end)()');
    const [group, map, x, y] = String(v).split(',').map(Number);
    return Number.isFinite(x) ? { group, map, x, y, raw: v } : { raw: v };
  }
}

// ---- the phone ----
const keyPoint = async (page, key) => {
  const d = await page.locator('[data-key=Dpad]').boundingBox();
  const arms = { Right: [0.9, 0.5], Left: [0.1, 0.5], Up: [0.5, 0.1], Down: [0.5, 0.9] };
  if (arms[key]) return { x: d.x + d.width * arms[key][0], y: d.y + d.height * arms[key][1] };
  const b = await page.locator(`[data-key=${key}]`).boundingBox();
  return { x: b.x + b.width / 2, y: b.y + b.height / 2 };
};
async function touch(cdp, type, points) { await cdp.send('Input.dispatchTouchEvent', { type, touchPoints: points.map((p) => ({ x: p.x, y: p.y, id: p.id ?? 1 })) }); }
async function hold(phone, key, ms = 160) {
  const p = await keyPoint(phone.page, key);
  await touch(phone.cdp, 'touchStart', [p]);
  await sleep(ms);
  await touch(phone.cdp, 'touchEnd', []);
  await sleep(120);
}

async function openPhone(profile, base, hostPort) {
  const device = { ...PW.pw.devices[profile.device] };
  delete device.defaultBrowserType;
  const ctx = await PW.browser.newContext({ ...device, ...(profile.viewport ? { viewport: profile.viewport } : {}), locale: 'es-ES' });
  const phone = { ctx, errors: [], csp: [], sockets: 0, profile };
  phone.page = await ctx.newPage();
  phone.page.on('pageerror', (e) => phone.errors.push(String(e)));
  phone.page.on('console', (m) => { if (/Content Security Policy/.test(m.text())) phone.csp.push(m.text()); });
  // the WebSocket still goes to the real host; the route only lets the test cut it (the phone lost)
  await phone.page.routeWebSocket(/\/ws$/, (ws) => { phone.sockets++; const server = ws.connectToServer(); phone.cur = { ws, server }; });
  phone.cdp = await ctx.newCDPSession(phone.page);
  phone.base = `http://127.0.0.1:${hostPort}`;
  return phone;
}
const cutSocket = async (phone) => { phone.cur.server.close(); phone.cur.ws.close(); };

// The D-pad walks one tile at a time, round a square: right, down, left, up. The bench seeds stand by the player's house door (bpee 4,9 with
// the door at 5,8; bpre 6,8 under the door at 6,7), and the old walk (right, left, down, up, two 420 ms holds each, about four tiles) went
// Down to the fence and back Up into the door on every run: the check read the door tile, or the house when its read fell after the map
// load. Now each press is a short tap (one step at most), and Up comes last, one column left of Down: back
// towards the seed row, where seat 1's figure or a house wall stands, so it never reaches a door.
// Seat 2 free for the pad: still (lib/coop.lua _cp_still) and not replaying FireRed's Quest Log, the "Previously on your quest..." recap of
// CONTINUE, which walks the player by itself and ignores the D-pad (pret pokefirered FieldGetPlayerInput) while _cp_still says true
const seatFree = async (host) => (await host.lua(1, '(coop.client:_cp_still() and not coop.client:_ql_replaying())')) === 'true';
// The player's position once it has stopped: two equal reads 400 ms apart while it is free (a door, a warp or a script holds it, so a read
// in the middle of one is never taken as the end of the walk)
async function settled(host) {
  const free = () => seatFree(host);
  let a = await host.where(1);
  for (let i = 0; i < 15; i++) {
    await sleep(400);
    const b = await host.where(1);
    if (b.raw === a.raw && (await free())) return b;
    a = b;
  }
  return a;
}
// One D-pad direction from `before`: 100 ms taps (6 frames; a step takes 16, and a second one starts only if the key is still held when the
// first ends) until the player stands on another tile; the first tap may only turn it (a turn when it faces another way, pret
// CheckMovementInputNotOnBike), a wall or a figure stops it for good
async function walkOne(host, phone, key, before, tries = 4) {
  let after = before;
  for (let t = 0; t < tries && after.raw === before.raw; t++) {
    await hold(phone, key, 100);
    after = await settled(host);
  }
  return after;
}
const shown = (phone) => phone.page.evaluate(() => globalThis.padAv?.screenQ?.shown ?? 0);
const canvasColors = (phone) => phone.page.evaluate(() => {
  const d = document.getElementById('screen').getContext('2d').getImageData(0, 0, 240, 160).data;
  const seen = new Set();
  for (let i = 0; i < d.length; i += 16) { seen.add((d[i] << 16) | (d[i + 1] << 8) | d[i + 2]); if (seen.size > 64) break; }
  return seen.size;
});

// the play phase every phone goes through: pictures, the D-pad walks the player, START/A/B drive the menu, seat 1 stays still
async function playPhase(host, phone, fam, label) {
  const tag = `${label}`;
  // a picture that has not changed is not sent again, so a standing player gives the first picture only; the walk below makes the rest
  assert.ok(await until(async () => (await shown(phone)) >= 1, 15000), `${tag}: no picture reaches the page`);
  // the player is free in the overworld
  const diag = async () => JSON.stringify({ ow: await host.lua(1, 'coop.client.save:overworld()'), cb2: await host.lua(1, `emu:read32(${FAMILIES[fam].cb2})`), pos: await host.where(1), still: await host.lua(1, 'coop.client:_cp_still()'), info: await host.info(), tail: host.tail(1500) });
  // the seat joined the pair game from the title screen: the phone's own A and START take it to the overworld (as a player's thumb does)
  const ow = async () => (await host.lua(1, 'coop.client.save:overworld()')) === 'true';
  let reached = false;
  for (let i = 0; i < 60 && !reached; i++) {
    if (await ow()) { reached = true; break; }
    await hold(phone, i % 2 === 0 ? 'A' : 'Start', 120);
    await sleep(700);
  }
  assert.ok(reached, `${tag}: seat 2 is not in the overworld ${await diag()}`);
  // B, as a thumb does, until the seat is free: it closes a message and skips FireRed's Quest Log recap (seatFree)
  for (let i = 0; i < 24 && !(await seatFree(host)); i++) { await hold(phone, 'B', 120); await sleep(700); }
  assert.ok(await seatFree(host), `${tag}: seat 2 is not free ${await diag()}`);
  const seat1 = await host.where(0);
  // D-pad: right, down, left, up, one tile each (see walkOne); each direction that finds room moves the player the right way on the right
  // axis, and none takes it off the map (a door, a map edge)
  const shown0 = await shown(phone);
  const moves = {};
  for (const [key, axis, sign] of [['Right', 'x', 1], ['Down', 'y', 1], ['Left', 'x', -1], ['Up', 'y', -1]]) {
    const before = await settled(host);
    assert.ok(before.x !== undefined, `${tag}: no position: ${before.raw}`);
    const after = await walkOne(host, phone, key, before);
    const d = (after[axis] - before[axis]) * sign;
    const other = axis === 'x' ? 'y' : 'x';
    moves[key] = { d, off: after[other] - before[other], from: before.raw, to: after.raw };
    console.log(`# ${tag} ${key}: ${before.raw} -> ${after.raw}`);
    assert.ok(after.group === before.group && after.map === before.map, `${tag}: ${key} took the player off the map: ${before.raw} -> ${after.raw}`);
    assert.ok(d >= 0 && moves[key].off === 0, `${tag}: ${key} moved the wrong way: ${before.raw} -> ${after.raw}`);
  }
  assert.ok(Object.values(moves).filter((m) => m.d > 0).length >= 2, `: the D-pad walked the player in fewer than two directions (the others may face a wall) `);
  assert.ok(await until(async () => (await shown(phone)) >= shown0 + 10, 10000), `${tag}: the walk did not stream pictures (${shown0} -> ${await shown(phone)})`);
  assert.ok(await until(async () => (await canvasColors(phone)) > 8, 8000), `${tag}: the canvas holds no game picture (${await canvasColors(phone)} colours)`);
  assert.ok((await host.info()).sent > 20, `${tag}: the host sent no pictures`);
  // START opens the menu, DOWN moves its cursor, A opens an entry, B closes it, B closes the menu
  const free = async () => (await host.lua(1, 'coop.client:_cp_still()')) === 'true';
  const rd = (addr) => host.lua(1, `emu:read8(${addr})`).then(Number);
  const cb2 = () => host.lua(1, `emu:read32(${FAMILIES[fam].cb2})`);
  const cb2Walk = await cb2();
  let opened = false;
  for (let i = 0; i < 4 && !opened; i++) { await hold(phone, 'Start', 120); await sleep(500); opened = (await rd(FAMILIES[fam].cnt)) > 0 && !(await free()); }
  assert.ok(opened, `${tag}: START did not open the menu`);
  const c0 = await rd(FAMILIES[fam].cur);
  await hold(phone, 'Down', 120);
  await sleep(300);
  const c1 = await rd(FAMILIES[fam].cur);
  assert.notEqual(c1, c0, `${tag}: DOWN did not move the menu cursor (${c0} -> ${c1})`);
  // the BAG entry (action id 2 in both games): the D-pad takes the cursor to it, A opens a whole screen
  const count = await rd(FAMILIES[fam].cnt);
  let bag = -1;
  for (let i = 0; i < count; i++) if ((await rd(FAMILIES[fam].act + i)) === 2) bag = i;
  assert.ok(bag >= 0, `${tag}: no BAG entry in the menu (${count} entries)`);
  for (let i = 0; i < count && (await rd(FAMILIES[fam].cur)) !== bag; i++) { await hold(phone, 'Down', 120); await sleep(300); }
  assert.equal(await rd(FAMILIES[fam].cur), bag, `${tag}: the D-pad did not take the cursor to BAG`);
  let cb2Sub = cb2Walk;
  const aLog = [];
  for (let i = 0; i < 3 && cb2Sub === cb2Walk; i++) {
    await hold(phone, 'A', 120);
    await sleep(1500);
    cb2Sub = await cb2();
    aLog.push(`${i}: cursor ${await rd(FAMILIES[fam].cur)} cb2 ${cb2Sub} mask ${(await host.info()).mask}`);
  }
  assert.notEqual(cb2Sub, cb2Walk, `${tag}: A did not open the BAG (callback2 ${cb2Walk}; ${aLog.join(' | ')}) ${await diag()}`);
  let closed = false;
  for (let i = 0; i < 8 && !closed; i++) { await hold(phone, 'B', 120); await sleep(800); closed = await free(); }
  assert.ok(closed, `${tag}: B did not close the menu again`);
  const seat1After = await host.where(0);
  assert.equal(seat1After.raw, seat1.raw, `${tag}: seat 1 moved while the phone played`);
  return { moves };
}

for (const fam of only) {
  const def = FAMILIES[fam];
  if (!def) continue;
  const base = existsSync(GODOT) ? findRom(def.base) : null;
  const patch = def.hack ? patchOf(def.hack) : '';
  const local = join(ROOT, `.local-${fam}`);
  const sav = join(local, 'bl4', 'solo.sav');
  const state = join(local, 'states', 'littleroot.ss0');
  const skip = !PW ? 'no headless Chromium (set PLAYWRIGHT_DIR to a folder with playwright installed)' : !existsSync(GODOT) ? 'no Godot' : !base ? `no ${def.base.gameCode} dump`
    : def.hack && !patch ? 'no patch' : !existsSync(sav) && !existsSync(state) ? `no bench state for ${fam}` : false;
  test(`${fam}: a phone (Android by the link, iPhone by the code) plays seat 2 of the real game (check_phone_controller_e2e.gd)`, { skip, timeout: 1200000 }, async () => {
    const scratch = scratchEnv('bl9b');
    const ctl = join(dirname(scratch.env.COOP_PORTAL_CFG), 'ctl');
    mkdirSync(ctl, { recursive: true });
    let host = null;
    const phones = [];
    try {
      const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
      delete env.COOP_PORTAL_CFG;
      mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
      if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
      if (!existsSync(sav)) { // the seed game: the bench saves natively from the Littleroot state (play-alone-seed-game), as bl4-solo does
        const bench = spawnSync('node', ['harness/run.mjs', 'play-alone-seed-game'], { cwd: ROOT, encoding: 'utf8', timeout: 400000, windowsHide: true,
          env: { ...process.env, COOP_LOCAL: local, COOP_ROM: base, ...(patch ? { COOP_PATCH: patch } : {}) } });
        assert.ok(bench.status === 0 && existsSync(sav), `play-alone-seed-game: ${bench.stdout.slice(-1500)}${bench.stderr.slice(-500)}`);
      }
      host = new Host(env, [`--rom=${base}`, `--sav=${sav}`, ...(patch ? [`--patch=${patch}`] : [])], ctl);
      assert.ok(await host.ready(), `the host did not start: ${host.tail()}`);
      assert.ok((await host.rpc({ cmd: 'seat1_overworld' })).ok, `seat 1 did not reach the overworld: ${host.tail()}`);
      let inf = await host.info();
      assert.equal(inf.state, 'pairing', 'the phone seat is offered (the QR is up)');

      // ---- 1. the Android phone pairs by the link ----
      const android = await openPhone({ device: 'Pixel 7', viewport: { width: 915, height: 412 } }, null, inf.port);
      phones.push(android);
      await android.page.goto(`${android.base}/#t=${inf.token}`);
      assert.ok(!android.page.url().includes('#t='), 'the token is gone from the address bar at once');
      await android.page.click('#startGo');
      assert.ok(await until(async () => (await host.info()).connected, 10000), `the Android phone did not pair: ${host.tail()}`);
      inf = await host.info();
      assert.equal(inf.state, 'joined', 'paired: no game on the phone seat yet');
      assert.ok(await android.page.evaluate(() => !!localStorage.getItem('pad.key')), 'the host gave the phone a key to rejoin with');
      assert.ok(await until(async () => (await host.info()).connected && (await android.page.evaluate(() => document.getElementById('status').hidden)), 5000), 'no connection-lost banner');

      // ---- 2. the pair game starts, the phone plays ----
      assert.ok((await host.rpc({ cmd: 'pair' }, 240000)).ok, `the pair game did not start: ${host.tail()}`);
      inf = await host.info();
      assert.equal(inf.state, 'playing', 'a phone in a running game is "playing"');
      assert.ok(inf.seat2_core && inf.seat1_partner, 'both seats run the pair game');
      await playPhase(host, android, fam, 'android');
      assert.equal(android.errors.length, 0, `page errors: ${android.errors}`);
      assert.deepEqual(android.csp, [], 'no CSP violation');

      // ---- 3. the phone lost and back keeps the seat ----
      const pos = await host.where(1);
      await cutSocket(android);
      assert.ok(await until(async () => (await host.info()).state === 'lost', 8000), `phone lost: the seat waits (${(await host.info()).state})`);
      inf = await host.info();
      assert.ok(inf.seat2_core && inf.mask === 0, 'while the phone is lost the seat keeps its game and holds no key');
      assert.ok(await until(async () => (await host.info()).connected, 15000), 'the page reconnects by itself');
      inf = await host.info();
      assert.equal(inf.state, 'playing', 'back: the same seat, still playing');
      assert.ok(android.sockets >= 2, 'a second socket was opened by the page');
      assert.equal((await host.where(1)).raw, pos.raw, 'the seat game was not touched while the phone was away');
      // a tile right and back (the iPhone below starts where the Android left off)
      await walkOne(host, android, 'Left', await walkOne(host, android, 'Right', pos));
      assert.ok(await until(async () => (await host.info()).sent > inf.sent, 5000), 'pictures flow again after the rejoin');

      // ---- 4. Disconnect frees the seat, the old link and key no longer work ----
      const oldToken = inf.token;
      await host.rpc({ cmd: 'disconnect' });
      assert.ok(await until(async () => !(await host.info()).connected, 5000), 'Disconnect drops the phone');
      inf = await host.info();
      assert.equal(inf.state, 'pairing', 'Disconnect frees the seat for another phone');
      assert.notEqual(inf.token, oldToken, 'Disconnect renews the link');
      assert.ok(await until(() => android.page.evaluate(() => !document.getElementById('join').hidden), 10000), 'the dropped page asks for the code, it does not rejoin by itself');
      assert.ok(!(await host.info()).connected, 'still free: the old key is dead');
      assert.ok((await host.info()).seat2_core, 'the seat game goes on without a phone');

      // ---- 5. the iPhone pairs by the code (one wrong first) and plays ----
      const iphone = await openPhone({ device: 'iPhone 14', viewport: { width: 390, height: 664 } }, null, inf.port);
      phones.push(iphone);
      await iphone.page.goto(`${iphone.base}/`);
      assert.ok(await until(() => iphone.page.evaluate(() => !document.getElementById('start').hidden), 5000), 'the plain link shows the start button');
      await iphone.page.click('#startGo');
      assert.ok(await until(() => iphone.page.evaluate(() => !document.getElementById('join').hidden), 5000), 'no credential: the page asks for the code');
      await iphone.page.fill('#code', inf.code === 'ZZZZ' ? 'YYYY' : 'ZZZZ');
      await iphone.page.click('#codeGo');
      await sleep(800);
      assert.ok(!(await host.info()).connected, 'a wrong code does not pair');
      await iphone.page.fill('#code', inf.code);
      await iphone.page.click('#codeGo');
      assert.ok(await until(async () => (await host.info()).connected, 10000), `the iPhone did not pair by the code: ${host.tail()}`);
      inf = await host.info();
      assert.equal(inf.state, 'playing', 'the game is still running for the new phone');
      assert.ok(/iPhone/.test(await iphone.page.evaluate(() => navigator.userAgent)), 'the iPhone profile');
      await playPhase(host, iphone, fam, 'iphone');
      assert.equal(iphone.errors.length, 0, `page errors: ${iphone.errors}`);
      assert.deepEqual(iphone.csp, [], 'no CSP violation');

      // ---- 6. the end ----
      await host.rpc({ cmd: 'quit_phone' });
      assert.ok(await until(async () => (await host.info()).state === 'off', 5000), `quit frees the seat completely ${JSON.stringify(await host.info())}`);
      await host.rpc({ cmd: 'quit' });
      const code = await Promise.race([host.exited, sleep(60000).then(() => 'timeout')]);
      assert.ok(!/SCRIPT ERROR|Parse Error/.test(host.log), host.tail());
      assert.ok(code === 0 || code === 'timeout', `exit ${code}: ${host.tail()}`);
    } finally {
      for (const p of phones) await p.ctx.close().catch(() => {});
      if (host && host.proc.exitCode === null) { host.proc.kill('SIGTERM'); await Promise.race([host.exited, sleep(5000)]); }
      scratch.cleanup();
    }
  });
}
