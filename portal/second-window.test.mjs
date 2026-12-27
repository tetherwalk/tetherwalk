// SPDX-License-Identifier: GPL-3.0-or-later

// "Open another window" on a PC with two monitors: the second window opens on the other one, ready for full screen; with one monitor
// it opens a step down and right of the first, as before. Real processes under Xvfb (nothing shows on a display), two monitors declared
// with xrandr on one virtual screen; the window's place is read from the X server (project/tests/check_second_window.gd).
// Skips without Godot, xvfb-run, xrandr or xwininfo.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const has = (tool, arg) => spawnSync(tool, [arg]).error === undefined;
const skip = !existsSync(GODOT) ? 'no Godot' : process.platform !== 'linux' || !has('xvfb-run', '--help') || !has('xrandr', '--version') || !has('xwininfo', '-version') ? 'no X tools' : false;
// LEFT 1920x1080 and RIGHT 1280x720 on one screen of 3200x1080
const TWO = 'o=$(xrandr | awk \'/ connected/{print $1; exit}\'); xrandr --setmonitor LEFT 1920/508x1080/286+0+0 "$o"; xrandr --setmonitor RIGHT 1280/339x720/190+1920+0 none; exec "$@"';

function open(t, { monitors, on }) {
  const scratch = scratchEnv('sw');
  t.after(() => scratch.cleanup());
  const env = { ...scratch.env, ...ownPorts() };
  delete env.COOP_PORTAL_CFG; // each window takes its seat and its own files, as it does for a player
  delete env.COOP_ROM;
  const screen = monitors === 2 ? '3200x1080x24' : '1920x1080x24';
  const wrap = monitors === 2 ? ['sh', '-c', TWO, 'sh'] : [];
  const r = spawnSync('xvfb-run', ['-a', '-s', `-noreset -screen 0 ${screen}`, ...wrap, GODOT, '--path', PROJECT, '--script', 'res://tests/check_second_window.gd',
    '--display-driver', 'x11', '--rendering-driver', 'opengl3', '--audio-driver', 'Dummy', '--', `--on=${on}`], { encoding: 'utf8', timeout: 300000, env });
  const text = `${r.stdout}\n${r.stderr}`;
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  const got = Object.fromEntries(text.split('\n').filter((l) => l.startsWith('SW ')).map((l) => l.slice(3).split('=')));
  t.diagnostic(JSON.stringify(got));
  assert.equal(got.monitors, String(monitors), text.slice(-2000));
  assert.equal(got.opened, '', text.slice(-2000));
  const [x, y, w, h] = String(got.other).split(',').map(Number);
  assert.ok(w > 0 && h > 0, `no second window: ${text.slice(-2000)}`);
  return { x, y, w, h };
}

const inside = (r, m) => r.x >= m.x && r.y >= m.y && r.x + r.w <= m.x + m.w && r.y + r.h <= m.y + m.h;
const LEFT = { x: 0, y: 0, w: 1920, h: 1080 };
const RIGHT = { x: 1920, y: 0, w: 1280, h: 720 };

test('two monitors, opened from the left one: the second window is on the right one', { skip, timeout: 330000 }, (t) => {
  const r = open(t, { monitors: 2, on: 0 });
  assert.ok(inside(r, RIGHT), JSON.stringify(r));
  assert.ok(r.w >= 900 && r.h >= 500, `three quarters of that monitor: ${JSON.stringify(r)}`);
});

test('two monitors, opened from the right one: the second window is on the left one', { skip, timeout: 330000 }, (t) => {
  const r = open(t, { monitors: 2, on: 1 });
  assert.ok(inside(r, LEFT), JSON.stringify(r));
});

test('one monitor: the second window is the size it always was, on that monitor', { skip, timeout: 330000 }, (t) => {
  const r = open(t, { monitors: 1, on: 0 });
  assert.ok(inside(r, LEFT), JSON.stringify(r));
  assert.ok(r.w <= 800, `not resized to the monitor: ${JSON.stringify(r)}`);
});
