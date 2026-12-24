// SPDX-License-Identifier: GPL-3.0-or-later

// "Prepare OBS": the Godot client (obs_ws.gd, obs_setup.gd) against a fake obs-websocket 5
// server (portal/obs-fake.mjs). One headless Godot run (check_obs_ws.gd in driver mode) plays every scenario below against its own fake server;
// the tests then read what the fake received and what state it ended in. Also measures the overlay's real rectangles in Chromium and holds the
// plan's rectangles to them (set PLAYWRIGHT_DIR to a folder whose node_modules holds playwright; without one that test is skipped).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { spawn } from 'node:child_process';
import { existsSync, readFileSync, writeFileSync, mkdirSync, rmSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import http from 'node:http';
import { findGodot } from '../harness/lib/platform.mjs';
import { startChromium, NO_CHROMIUM } from '../harness/lib/chromium.mjs';
import { FakeObs, DEFAULT_DEVICES, b64sha256 } from './obs-fake.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const PROJECT = join(here, 'project');
const GODOT = findGodot();
const SKIP_GODOT = existsSync(GODOT) ? false : 'no Godot';
const THEME = 'https://example.com/theme';
const PRESETS = ['top-left', 'top-right', 'bottom-left', 'bottom-right', 'side'];
const FORMATS = ['landscape', 'vertical'];
const SCENE = { landscape: 'Tetherwalk', vertical: 'Tetherwalk vertical' };
const OURS = (fmt) => ['game', 'camera', 'overlay', 'theme'].map((k) => `${SCENE[fmt]} ${k}`);
const DEVICE = DEFAULT_DEVICES[1].itemValue;
const WINDOW = 'Tetherwalk:Engine:Tetherwalk.exe';
const near = (a, b, eps = 0.01) => Math.abs(a - b) <= eps;

// ---- the scenarios: one fake server and one driver case each ----
const fakes = {};
const cases = [];
async function scenario(id, opts, seed, c) {
  const f = new FakeObs(opts);
  seed?.(f);
  await f.start();
  fakes[id] = f;
  f.before = f.state(); // what the player had before Prepare OBS
  cases.push({ id, port: f.port, os: f.os, ...c });
  return f;
}
const seedUser = (f) => { // the player's own scene and sources
  f.addScene('Main');
  f.addInput('My chat', 'browser_source', { url: 'https://chat.example/x' }, 'Main');
  f.addInput('My alert', 'image_source', { file: 'alert.png' }, 'Main');
};

const V = { w: 1080, h: 1920 };
const matrixIds = [];
let n = 0;
for (const format of FORMATS) for (const preset of PRESETS) for (const cam of [true, false]) for (const theme of [true, false]) {
  const screen = n % 2 ? 'ds' : 'gba'; const mirror = (n >> 1) % 2 === 1;
  const id = `matrix|${format}|${preset}|${cam ? 'cam' : 'nocam'}|${theme ? 'theme' : 'notheme'}`;
  matrixIds.push({ id, format, preset, cam, theme, screen, mirror });
  await scenario(id, format === 'vertical' ? { canvas: V } : {}, seedUser, { op: 'prepare', format, preset, screen, mirror, camera_device: cam ? DEVICE : '', theme_url: theme ? THEME : '', runs: [{}, {}] });
  n += 1;
}
await scenario('existing', {}, (f) => { // our scene exists with the player's sources among ours, our overlay on the wrong end and our camera out of the scene
  seedUser(f);
  f.addScene('Tetherwalk');
  f.addInput('My logo', 'image_source', { file: 'logo.png' }, 'Tetherwalk');
  f.addInput('Tetherwalk overlay', 'browser_source', { url: 'http://old.example/', width: 800, height: 600, fps: 60 }, 'Tetherwalk');
  f.addInput('My frame', 'image_source', { file: 'frame.png' }, 'Tetherwalk');
  f.addInput('Tetherwalk camera', 'dshow_input', { video_device_id: 'old' });
}, { op: 'prepare', format: 'landscape', preset: 'top-left', camera_device: DEVICE, runs: [{}, {}] });
await scenario('name_taken', {}, (f) => { seedUser(f); f.addInput('Tetherwalk game', 'image_source', { file: 'mine.png' }, 'Main'); }, { op: 'prepare', format: 'landscape' });
await scenario('canvas_scaled', { canvas: { w: 1280, h: 720 } }, null, { op: 'prepare', format: 'landscape', preset: 'bottom-right', camera_device: DEVICE });
await scenario('canvas_scaled_vertical', { canvas: { w: 720, h: 1280 } }, null, { op: 'prepare', format: 'vertical', preset: 'side', camera_device: DEVICE });
await scenario('canvas_wrong', { canvas: { w: 1920, h: 1080 } }, null, { op: 'prepare', format: 'vertical' });
await scenario('canvas_odd', { canvas: { w: 1920, h: 1200 } }, null, { op: 'prepare', format: 'landscape' });
await scenario('cam_unknown_size', { cameraSize: null }, null, { op: 'prepare', format: 'landscape', preset: 'top-right', camera_device: DEVICE });
for (const [w, h] of [[640, 480], [1000, 1000], [1920, 1080], [1080, 1920]]) {
  await scenario(`cam_size_${w}x${h}`, { cameraSize: { w, h } }, null, { op: 'prepare', format: 'landscape', preset: 'top-right', camera_device: DEVICE });
}
await scenario('no_window', { windows: [{ itemName: '[obs64.exe]: OBS', itemValue: 'OBS:Qt:obs64.exe' }] }, null, { op: 'prepare', format: 'landscape' });
await scenario('window_kept', {}, (f) => { f.addScene('Tetherwalk'); f.addInput('Tetherwalk game', 'window_capture', { window: 'Mine:Cls:mine.exe', method: 0 }, 'Tetherwalk'); }, { op: 'prepare', format: 'landscape' });
await scenario('cam_then_none', {}, seedUser, { op: 'prepare', format: 'landscape', preset: 'top-left', runs: [{ camera_device: DEVICE, theme_url: THEME }, { camera_device: '', theme_url: '' }] });
await scenario('os_linux', { os: 'Linux' }, null, { op: 'prepare', format: 'landscape', preset: 'side', camera_device: '/dev/video2', theme_url: THEME });
await scenario('os_mac', { os: 'macOS', canvas: V }, null, { op: 'prepare', format: 'vertical', preset: 'top-left', camera_device: 'AVCAM-1' });
await scenario('os_mac_unversioned_alt', { os: 'macOS', kinds: ['browser_source', 'window_capture', 'macos-avcapture'] }, null, { op: 'prepare', format: 'landscape', camera_device: 'AVCAM-2' });
await scenario('cameras_probe', {}, seedUser, { op: 'cameras' });
await scenario('cameras_existing', {}, (f) => { f.addScene('Tetherwalk'); f.addInput('Tetherwalk camera', 'dshow_input', { video_device_id: '' }, 'Tetherwalk'); }, { op: 'cameras' });
// a probe an earlier connection left behind, alone and next to the player's own camera
const leftProbe = (f) => { seedUser(f); f.addInput('Tetherwalk camera probe', 'dshow_input', {}, 'Main'); };
await scenario('cameras_left_probe', {}, leftProbe, { op: 'cameras' });
await scenario('cameras_left_probe_and_own', {}, (f) => { leftProbe(f); f.addInput('My camera', 'dshow_input', { video_device_id: '' }, 'Main'); }, { op: 'cameras' });
await scenario('cameras_linux', { os: 'Linux' }, null, { op: 'cameras' });
await scenario('cameras_mac', { os: 'macOS' }, null, { op: 'cameras' });
await scenario('cameras_no_kind', { kinds: ['browser_source', 'window_capture'] }, null, { op: 'cameras' });
await scenario('pw_ok', { password: 'hunter2 ✓' }, null, { op: 'prepare', password: 'hunter2 ✓', format: 'landscape' });
await scenario('pw_open_ok', { password: 'hunter2' }, null, { op: 'open', password: 'hunter2' });
await scenario('pw_wrong', { password: 'hunter2' }, null, { op: 'prepare', password: 'nope' });
await scenario('pw_missing', { password: 'hunter2' }, null, { op: 'prepare', password: '' });
await scenario('pw_cameras_wrong', { password: 'hunter2' }, null, { op: 'cameras', password: 'nope' });
await scenario('pw_not_needed', {}, null, { op: 'open', password: 'extra' });
await scenario('old_version', { version: '4.9.1' }, null, { op: 'prepare' });
await scenario('no_hello', { hello: false }, null, { op: 'prepare' });
await scenario('closed_midway', { closeAfter: 1 }, null, { op: 'prepare', format: 'landscape' });
await scenario('refused_request', { failures: [{ type: 'GetSceneList', code: 205, comment: 'Something broke' }] }, null, { op: 'prepare' });
await scenario('refused_write', { failures: [{ type: 'CreateInput', code: 605, comment: 'Input kind not found.' }] }, null, { op: 'prepare' });
await scenario('silent', { silent: ['GetVersion'] }, null, { op: 'request', type: 'GetVersion', timeout: 600 });
// A port nothing listens on. Not freePort(): a port that was free a moment ago is handed to the next listener, and a second suite run
// at the same time (./check.sh runs other tests alongside) creates its fakes on the same ephemeral range; the "unreachable" case then
// reached a live fake, which answered it (ok=true) and had its own scene state overwritten (measured: 1 failure of each kind in 30 runs).
// Ephemeral ports start at 32768, so a low port is never given to a listener; 9 (discard) is the one check_obs_ws.gd uses too.
const dead = 9;
cases.push({ id: 'unreachable', op: 'prepare', port: dead });
cases.push({ id: 'unreachable_cameras', op: 'cameras', port: dead });
const vec = { password: 'pässwörd ✓ ' + crypto.randomBytes(6).toString('hex'), salt: crypto.randomBytes(24).toString('base64'), challenge: crypto.randomBytes(24).toString('base64') };
cases.push({ id: 'auth_random', op: 'auth', ...vec });
cases.push({ id: 'rects', op: 'rects' });

// ---- the one Godot run ----
const results = {}; // id -> [result per run]
let driverError = null;
if (!SKIP_GODOT) {
  const dir = mkdtempSync(join(tmpdir(), 'obs-ws-'));
  const file = join(dir, 'cases.json');
  writeFileSync(file, JSON.stringify(cases));
  try {
    const out = await new Promise((resolve, reject) => {
      const child = spawn(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_obs_ws.gd'], {
        windowsHide: true,
        env: { ...process.env, OBSWS_CASES: file, XDG_DATA_HOME: join(dir, 'data'), APPDATA: join(dir, 'data'), COOP_PORTAL_LANG: 'en' } });
      let text = '';
      child.stdout.on('data', (d) => { text += d; });
      child.stderr.on('data', (d) => { text += d; });
      const timer = setTimeout(() => { child.kill(); reject(new Error('the Godot driver took more than 4 minutes')); }, 240_000);
      child.on('exit', () => { clearTimeout(timer); resolve(text); });
      child.on('error', reject);
    });
    for (const line of out.split('\n')) {
      if (!line.startsWith('OBSWS_RESULT ')) continue;
      const r = JSON.parse(line.slice(13));
      (results[r.id] ??= [])[r.run] = r.result;
    }
    const scriptErrors = out.split('\n').filter((l) => /SCRIPT ERROR|Parse Error/.test(l));
    if (scriptErrors.length) driverError = scriptErrors.join('\n');
  } catch (e) { driverError = String(e); } finally { rmSync(dir, { recursive: true, force: true }); }
  await new Promise((r) => setTimeout(r, 300)); // let the fake servers see the last sockets close
}
for (const f of Object.values(fakes)) await f.stop();

const T = (name, fn) => test(name, { skip: SKIP_GODOT }, fn);
const R = (id, run = 0) => results[id]?.[run];
const sceneItems = (state, fmt) => state.scenes[SCENE[fmt]] ?? [];
const itemOf = (state, fmt, name) => sceneItems(state, fmt).find((it) => it.source === name);
const writes = /^(Create|Set|Remove)/;

T('the Godot driver ran every scenario without a script error', () => {
  assert.equal(driverError, null);
  for (const c of cases) assert.ok(results[c.id], 'no result for ' + c.id);
});

// ---- the handshake ----
T('the auth proof matches node crypto (a random password, salt and challenge)', () => {
  const secret = b64sha256(vec.password + vec.salt);
  assert.equal(R('auth_random').secret, secret);
  assert.equal(R('auth_random').auth, b64sha256(secret + vec.challenge));
  // and the documented shape: a fixed vector
  assert.equal(b64sha256(b64sha256('supersecretpassword' + 'lM1GncleQOaCu9lT1yeUZhFYnqhsLLP1G5lAGo3ixaI=') + '+IxH4CnCiqpX1rZDXWmcA4+vBJmp9sNQVJAkkM4mR1I='), '7BqtQEPd2Zs7kPP/eigiD8ZA24qx0AtupHYbJ2VHoyE=');
});
T('a password the server asks for: the right one gets in, the fake checked the proof', () => {
  assert.equal(R('pw_ok').ok, true);
  assert.equal(R('pw_open_ok').ok, true); assert.equal(R('pw_open_ok').version_ok, true); assert.equal(R('pw_open_ok').version, '5.5.2');
  assert.equal(fakes.pw_ok.authFailures, 0); assert.ok(fakes.pw_ok.identifies >= 1);
});
T('a wrong password is "bad_password", a missing one "password_needed"; neither writes anything', () => {
  assert.equal(R('pw_wrong').error, 'bad_password'); assert.equal(fakes.pw_wrong.authFailures, 1);
  assert.equal(R('pw_missing').error, 'password_needed'); assert.equal(fakes.pw_missing.identifies, 0);
  assert.equal(R('pw_cameras_wrong').error, 'bad_password');
  for (const id of ['pw_wrong', 'pw_missing', 'pw_cameras_wrong']) assert.equal(fakes[id].log.length, 0);
});
T('a password nobody asked for is not a problem', () => { assert.equal(R('pw_not_needed').ok, true); });
T('an old OBS is told apart: obs-websocket 4 (no Hello) and a version below 5', () => {
  assert.equal(R('old_version').error, 'old_obs'); assert.equal(R('old_version').detail, '4.9.1');
  assert.equal(R('no_hello').error, 'old_obs');
  assert.equal(fakes.old_version.log.length, 0); assert.equal(fakes.no_hello.log.length, 0);
});
T('OBS not running or its WebSocket server off is "unreachable", also for the camera list', () => {
  assert.equal(R('unreachable').ok, false); assert.equal(R('unreachable').error, 'unreachable');
  assert.equal(R('unreachable_cameras').error, 'unreachable');
});
T('a connection that dies midway is "closed"; a request OBS refuses names the request, the code and the reason', () => {
  assert.equal(R('closed_midway').error, 'closed');
  assert.equal(R('refused_request').error, 'request'); assert.equal(R('refused_request').detail, 'GetSceneList|205|Something broke');
  assert.equal(R('refused_write').error, 'request'); assert.match(R('refused_write').detail, /^CreateInput\|605\|/);
});
T('a request OBS never answers times out instead of hanging', () => {
  const r = R('silent');
  assert.equal(r.ok, false); assert.equal(r.code, 0); assert.equal(r.comment, 'timeout');
});

// ---- the matrix: every layout x position x camera x theme, run twice ----
for (const m of matrixIds) {
  T(`prepare ${m.id}: the scene, the sources, the fit; the second run changes nothing`, () => {
    const f = fakes[m.id];
    const run0 = R(m.id, 0); const run1 = R(m.id, 1);
    assert.equal(run0.ok, true, JSON.stringify(run0)); assert.equal(run1.ok, true, JSON.stringify(run1));
    assert.equal(run0.scene, SCENE[m.format]);
    assert.ok(run0.created.includes(SCENE[m.format]));
    assert.deepEqual(run1.created, [], 'the second run made something');
    // state after run 0 (the state run 1 found) equals the state after run 1: idempotent
    assert.deepEqual(f.starts[1], f.state());
    const st = f.state();
    const [gname, cname, oname, tname] = OURS(m.format);
    const want = [gname, ...(m.cam ? [cname] : []), oname, ...(m.theme ? [tname] : [])];
    const items = sceneItems(st, m.format);
    assert.deepEqual(items.map((it) => it.source), want, 'items bottom to top');
    assert.ok(items.every((it) => it.enabled));
    assert.deepEqual(Object.keys(st.inputs).filter((k) => k.startsWith('Tetherwalk')).sort(), [...want].sort());
    // kinds and settings
    assert.equal(st.inputs[gname].kind, 'window_capture');
    assert.equal(st.inputs[gname].settings.method, 2); assert.equal(st.inputs[gname].settings.window, WINDOW);
    assert.equal(st.inputs[oname].kind, 'browser_source');
    const lay = m.format === 'vertical' ? [1080, 1920] : [1920, 1080];
    assert.deepEqual([st.inputs[oname].settings.width, st.inputs[oname].settings.height], lay);
    const url = new URL(st.inputs[oname].settings.url);
    assert.equal(url.hostname, '127.0.0.1'); assert.equal(url.pathname, '/view/scene');
    assert.equal(url.searchParams.get('format'), m.format === 'vertical' ? 'vertical' : null);
    assert.equal(url.searchParams.get('cam'), !m.cam ? 'off' : m.preset === 'side' ? null : m.preset);
    if (m.cam) { assert.equal(st.inputs[cname].kind, 'dshow_input'); assert.equal(st.inputs[cname].settings.video_device_id, DEVICE); }
    if (m.theme) { assert.equal(st.inputs[tname].kind, 'browser_source'); assert.equal(st.inputs[tname].settings.url, THEME); assert.deepEqual([st.inputs[tname].settings.width, st.inputs[tname].settings.height], lay); }
    // the fit, against the rectangles (which the Chromium test below holds to the real overlay)
    const rc = results.rects[0][`${m.format}|${m.screen}|${m.mirror}|${m.preset}`];
    const tf = (name) => itemOf(st, m.format, name).transform;
    assert.equal(tf(gname).boundsType, 'OBS_BOUNDS_SCALE_INNER');
    assert.ok(near(tf(gname).positionX, rc.game.x) && near(tf(gname).positionY, rc.game.y) && near(tf(gname).boundsWidth, rc.game.w) && near(tf(gname).boundsHeight, rc.game.h), 'game ' + JSON.stringify(tf(gname)));
    assert.equal(tf(gname).alignment, 5);
    assert.equal(tf(oname).boundsType, 'OBS_BOUNDS_STRETCH');
    assert.ok(near(tf(oname).positionX, 0) && near(tf(oname).positionY, 0) && near(tf(oname).boundsWidth, lay[0]) && near(tf(oname).boundsHeight, lay[1]));
    if (m.theme) assert.ok(near(tf(tname).boundsWidth, lay[0]) && near(tf(tname).boundsHeight, lay[1]));
    if (m.cam) {
      const t = tf(cname);
      assert.ok(near(t.positionX, rc.cam.x) && near(t.positionY, rc.cam.y) && near(t.boundsWidth, rc.cam.w) && near(t.boundsHeight, rc.cam.h), 'camera ' + JSON.stringify(t));
      assert.equal(t.boundsType, 'OBS_BOUNDS_STRETCH'); // a camera of known size is cropped, then stretched
      assert.ok(t.cropLeft + t.cropRight + t.cropTop + t.cropBottom <= 2); // a 16:9 camera into a 16:9 hole
    }
    // the player's things are untouched
    for (const k of ['Main', 'Scene']) assert.deepEqual(st.scenes[k], f.before.scenes[k]);
    for (const k of ['My chat', 'My alert']) assert.deepEqual(st.inputs[k], f.before.inputs[k]);
    // what was sent: batches, only our names, nothing removed
    const names = new Set([...OURS(m.format), SCENE[m.format]]);
    for (const l of f.log) {
      assert.ok(!/^Remove/.test(l.type), 'removed something: ' + l.type);
      for (const k of ['sceneName', 'inputName', 'sourceName']) if (l.data[k] !== undefined && writes.test(l.type)) assert.ok(names.has(l.data[k]), `${l.type} touched ${l.data[k]}`);
    }
    assert.ok(f.conns.every((c) => c.messages <= 8), 'messages per run: ' + f.conns.map((c) => c.messages));
    assert.ok(f.log.some((l) => l.kind === 'batch'), 'requests go in batches');
  });
}

// ---- re-running with things already there ----
T('an existing scene: only our sources are fixed, the player\'s stay where they are, nothing is duplicated', () => {
  const f = fakes.existing; const st = f.state();
  assert.equal(R('existing', 0).ok, true, JSON.stringify(R('existing', 0))); assert.equal(R('existing', 1).ok, true);
  assert.deepEqual(R('existing', 1).created, []);
  const items = st.scenes.Tetherwalk.map((it) => it.source);
  assert.equal(new Set(items).size, items.length, 'a source twice: ' + items);
  const mine = items.filter((s) => s.startsWith('Tetherwalk'));
  assert.deepEqual(mine, ['Tetherwalk game', 'Tetherwalk camera', 'Tetherwalk overlay']);
  assert.deepEqual(items.filter((s) => s.startsWith('My')), ['My logo', 'My frame']); // their order
  assert.equal(st.inputs['My logo'].settings.file, 'logo.png'); assert.equal(st.inputs['My frame'].settings.file, 'frame.png');
  assert.equal(st.inputs['Tetherwalk overlay'].settings.fps, 60, 'a setting the player changed in our source stays');
  assert.match(st.inputs['Tetherwalk overlay'].settings.url, /cam=top-left/); assert.equal(st.inputs['Tetherwalk overlay'].settings.width, 1920);
  assert.equal(st.inputs['Tetherwalk camera'].settings.video_device_id, DEVICE);
  assert.deepEqual(f.starts[1], st);
  assert.ok(f.log.every((l) => !/^(Remove|CreateScene$)/.test(l.type)), JSON.stringify(f.log.filter((l) => /^(Remove|CreateScene$)/.test(l.type))));
  assert.deepEqual(st.scenes.Main, f.before.scenes.Main);
});
T('a source of the player with one of our names is refused, and nothing was written', () => {
  const r = R('name_taken'); assert.equal(r.ok, false); assert.equal(r.error, 'name_taken'); assert.equal(r.detail, 'Tetherwalk game');
  assert.deepEqual(fakes.name_taken.state(), fakes.name_taken.before);
  assert.ok(fakes.name_taken.log.every((l) => !writes.test(l.type)));
});
T('a window the player already picked in our game capture is kept; no Tetherwalk window found is a note, not an error', () => {
  assert.equal(R('window_kept').ok, true);
  assert.equal(fakes.window_kept.state().inputs['Tetherwalk game'].settings.window, 'Mine:Cls:mine.exe');
  assert.equal(R('no_window').ok, true); assert.deepEqual(R('no_window').notes, ['window']);
  assert.equal(fakes.no_window.state().inputs['Tetherwalk game'].settings.window ?? '', '');
});
T('a camera or theme that is no longer wanted is switched off, never removed; the overlay drops its camera frame', () => {
  const f = fakes.cam_then_none; const st = f.state();
  assert.equal(R('cam_then_none', 0).ok && R('cam_then_none', 1).ok, true);
  assert.equal(itemOf(f.starts[1], 'landscape', 'Tetherwalk camera').enabled, true);
  assert.equal(itemOf(st, 'landscape', 'Tetherwalk camera').enabled, false);
  assert.equal(itemOf(st, 'landscape', 'Tetherwalk theme').enabled, false);
  assert.ok(st.inputs['Tetherwalk camera'] && st.inputs['Tetherwalk theme']);
  assert.equal(new URL(st.inputs['Tetherwalk overlay'].settings.url).searchParams.get('cam'), 'off');
  assert.ok(f.log.every((l) => !/^Remove/.test(l.type)));
});

// ---- canvases ----
T('a smaller canvas of the same shape gets every rectangle scaled', () => {
  const rc = results.rects[0]['landscape|gba|false|bottom-right'];
  const st = fakes.canvas_scaled.state(); const s = 1280 / 1920;
  assert.equal(R('canvas_scaled').ok, true, JSON.stringify(R('canvas_scaled')));
  const g = itemOf(st, 'landscape', 'Tetherwalk game').transform; const o = itemOf(st, 'landscape', 'Tetherwalk overlay').transform; const c = itemOf(st, 'landscape', 'Tetherwalk camera').transform;
  assert.ok(near(g.positionX, rc.game.x * s) && near(g.boundsWidth, rc.game.w * s) && near(g.boundsHeight, rc.game.h * s));
  assert.ok(near(o.boundsWidth, 1280) && near(o.boundsHeight, 720));
  assert.ok(near(c.positionX, rc.cam.x * s) && near(c.positionY, rc.cam.y * s) && near(c.boundsWidth, rc.cam.w * s));
  assert.equal(itemOf(st, 'landscape', 'Tetherwalk overlay') && st.inputs['Tetherwalk overlay'].settings.width, 1920, 'the page itself is still drawn at 1920 x 1080');
  const sv = fakes.canvas_scaled_vertical.state();
  assert.equal(R('canvas_scaled_vertical').ok, true);
  assert.ok(near(itemOf(sv, 'vertical', 'Tetherwalk vertical overlay').transform.boundsHeight, 1280));
});
T('a canvas of another shape is refused with both sizes, before anything is written', () => {
  for (const id of ['canvas_wrong', 'canvas_odd']) {
    assert.equal(R(id).error, 'canvas', id);
    assert.ok(fakes[id].log.every((l) => !writes.test(l.type)));
    assert.deepEqual(fakes[id].state(), fakes[id].before);
  }
  assert.equal(R('canvas_wrong').detail, '1920x1080|1080x1920'); assert.equal(R('canvas_odd').detail, '1920x1200|1920x1080');
});

// ---- the camera's fit ----
T('a camera of any shape is cropped to the hole\'s shape and stretched onto it (never squeezed)', () => {
  const hole = results.rects[0]['landscape|gba|false|top-right'].cam; const holeAspect = hole.w / hole.h;
  for (const [w, h] of [[640, 480], [1000, 1000], [1920, 1080], [1080, 1920]]) {
    const id = `cam_size_${w}x${h}`;
    assert.equal(R(id).ok, true, id);
    const t = itemOf(fakes[id].state(), 'landscape', 'Tetherwalk camera').transform;
    assert.equal(t.boundsType, 'OBS_BOUNDS_STRETCH');
    assert.ok(near(t.boundsWidth, hole.w) && near(t.boundsHeight, hole.h));
    const aspect = (w - t.cropLeft - t.cropRight) / (h - t.cropTop - t.cropBottom);
    assert.ok(Math.abs(aspect - holeAspect) / holeAspect < 0.01, `${id}: ${aspect} vs ${holeAspect}`);
    assert.ok(t.cropLeft === t.cropRight && t.cropTop === t.cropBottom, 'centred');
  }
});
T('a camera whose size OBS does not know yet is scaled to outer bounds with "crop to bounds", and the player is told', () => {
  assert.equal(R('cam_unknown_size').ok, true);
  assert.deepEqual(R('cam_unknown_size').notes, ['camera_size']);
  const t = itemOf(fakes.cam_unknown_size.state(), 'landscape', 'Tetherwalk camera').transform;
  assert.equal(t.boundsType, 'OBS_BOUNDS_SCALE_OUTER'); assert.equal(t.cropToBounds, true);
});

// ---- other systems ----
T('Linux and macOS use their own input kinds and property names', () => {
  const lx = fakes.os_linux.state(); const mac = fakes.os_mac.state(); const alt = fakes.os_mac_unversioned_alt.state();
  assert.equal(R('os_linux').ok, true, JSON.stringify(R('os_linux')));
  assert.equal(lx.inputs['Tetherwalk game'].kind, 'xcomposite_input'); assert.equal(lx.inputs['Tetherwalk game'].settings.capture_window, WINDOW);
  assert.equal(lx.inputs['Tetherwalk camera'].kind, 'v4l2_input'); assert.equal(lx.inputs['Tetherwalk camera'].settings.device_id, '/dev/video2');
  assert.equal(R('os_mac').ok, true, JSON.stringify(R('os_mac')));
  assert.equal(mac.inputs['Tetherwalk vertical game'].kind, 'window_capture'); assert.equal(mac.inputs['Tetherwalk vertical camera'].kind, 'av_capture_input');
  assert.equal(mac.inputs['Tetherwalk vertical camera'].settings.device, 'AVCAM-1');
  assert.equal(R('os_mac_unversioned_alt').ok, true, JSON.stringify(R('os_mac_unversioned_alt')));
  assert.equal(alt.inputs['Tetherwalk camera'].kind, 'macos-avcapture');
});

// ---- the camera list ----
T('the camera list reads the device property; without a camera input it makes a probe and removes it again', () => {
  const r = R('cameras_probe'); const f = fakes.cameras_probe;
  assert.equal(r.ok, true, JSON.stringify(r));
  assert.deepEqual(r.devices, DEFAULT_DEVICES.map((d) => ({ name: d.itemName, value: d.itemValue })));
  const types = f.log.map((l) => l.type);
  assert.ok(types.indexOf('CreateInput') >= 0 && types.indexOf('RemoveInput') > types.indexOf('GetInputPropertiesListPropertyItems'));
  assert.deepEqual(f.state(), f.before, 'the probe is gone, the player\'s things are as they were');
  const probe = f.log.find((l) => l.type === 'CreateInput');
  assert.equal(probe.data.sceneItemEnabled, false); assert.equal(probe.data.inputKind, 'dshow_input');
});
T('the camera list uses a camera input that is already there (no probe)', () => {
  const r = R('cameras_existing'); const f = fakes.cameras_existing;
  assert.equal(r.ok, true); assert.equal(r.devices.length, 2);
  assert.ok(f.log.every((l) => !writes.test(l.type)));
  assert.deepEqual(f.state(), f.before);
});
T('the camera list per system, and the error when OBS has no camera input kind', () => {
  for (const id of ['cameras_left_probe', 'cameras_left_probe_and_own']) {
    assert.equal(R(id).ok, true, id);
    assert.deepEqual(fakes[id].names(), Object.keys(fakes[id].before.inputs).filter((k) => k !== 'Tetherwalk camera probe'), `${id}: only the probe is gone`);
  }
  assert.equal(R('cameras_linux').ok, true); assert.equal(R('cameras_linux').kind, 'v4l2_input');
  assert.equal(R('cameras_mac').ok, true); assert.equal(R('cameras_mac').kind, 'av_capture_input');
  assert.equal(R('cameras_no_kind').error, 'no_kind'); assert.equal(R('cameras_no_kind').detail, 'camera');
  for (const id of ['cameras_linux', 'cameras_mac']) assert.deepEqual(fakes[id].state(), fakes[id].before);
});

// ---- the overlay's real rectangles, measured in Chromium ----
const browser = SKIP_GODOT ? null : (await startChromium({ ignoreDefaultArgs: ['--hide-scrollbars'] }))?.browser ?? null;
if (browser) test.after(() => browser.close());
test('the plan\'s rectangles equal the overlay\'s real Game frame and webcam hole in Chromium, for every layout, screen, mirror and position', { skip: browser ? false : NO_CHROMIUM }, async () => {
  const obsDir = join(PROJECT, 'obs');
  const side = (label, area) => ({ label, badges: 3, badge_mask: 7, minutes: 125, area, deaths: 1, lives: 3, lives_max: 5, party: [] });
  const feed = { v: 1, live: true, challenge: { soul_link: true, permadeath: true }, room: 'ROOM-1', labels: { waiting: 'Waiting', nothing: 'Nothing yet', deaths: 'Deaths', badges: 'Badges', time: 'Time', area: 'Area', you: 'You', partner: 'Partner' },
    me: side('You', 'Route 101'), partner: side('Partner', 'Route 102'), links: [], graveyard: [], deaths: { me: 1, partner: 0, total: 1 }, icons: [], art: [], guide: { area: 'Route 101', spent: true, items_n: 0, items_got: 0, items: [], wild: [] } };
  const files = { '/obs.css': ['obs.css', 'text/css'], '/obs.js': ['obs.js', 'text/javascript'], '/obs-pixel.woff2': ['pixelify-sans-latin.woff2.bin', 'font/woff2'] };
  const srv = http.createServer((req, res) => {
    const p = new URL(req.url, 'http://x').pathname;
    if (p.startsWith('/api/')) { res.setHeader('content-type', 'application/json'); return res.end(JSON.stringify(feed)); }
    if (p.startsWith('/icon/') || p.startsWith('/skin/')) { res.statusCode = 404; return res.end('Not found'); }
    const f = files[p] || ['index.html', 'text/html'];
    res.setHeader('content-type', f[1]); res.end(readFileSync(join(obsDir, f[0])));
  });
  await new Promise((r) => srv.listen(0, '127.0.0.1', r));
  const ctx = await browser.newContext({ viewport: { width: 1920, height: 1080 } });
  const page = await ctx.newPage();
  const port = srv.address().port;
  const bad = []; let measured = 0;
  try {
    for (const format of FORMATS) {
      await page.setViewportSize(format === 'vertical' ? { width: 1080, height: 1920 } : { width: 1920, height: 1080 });
      for (const screen of ['gba', 'ds']) for (const mirror of [false, true]) for (const preset of PRESETS) {
        const q = `format=${format}&screen=${screen}&mirror=${mirror}&cam=${preset}&name=A`;
        await page.goto(`http://127.0.0.1:${port}/view/scene?${q}`);
        await page.waitForSelector('#obs-root > *');
        await page.evaluate(() => document.fonts.ready);
        const got = await page.evaluate(() => {
          const sc = document.querySelector('.view.scene').getBoundingClientRect();
          const rel = (e) => { if (!e) return null; const b = e.getBoundingClientRect(); return { x: b.left - sc.left, y: b.top - sc.top, w: b.width, h: b.height }; };
          return { canvas: { w: sc.width, h: sc.height }, game: rel(document.querySelector('.zone.game')), cam: rel(document.querySelector('.zone.cam')) };
        });
        const want = results.rects[0][`${format}|${screen}|${mirror}|${preset}`];
        measured += 1;
        const off = (a, b) => !a || !b || ['x', 'y', 'w', 'h'].some((k) => Math.abs(a[k] - b[k]) > 0.75);
        if (got.canvas.w !== want.canvas.w || got.canvas.h !== want.canvas.h || off(got.game, want.game) || off(got.cam, want.cam)) bad.push({ q, got, want });
      }
    }
  } finally { await ctx.close(); await new Promise((r) => srv.close(r)); }
  assert.equal(measured, 40);
  assert.deepEqual(bad, [], 'rectangles that drifted from the overlay');
});
