// SPDX-License-Identifier: GPL-3.0-or-later

// Watching the partner's battle: check_watch.gd in three modes (state, card, layout). No ROM.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url))), 'project');
const GODOT = findGodot();
const skip = existsSync(GODOT) ? false : 'no Godot';
const tmp = mkdtempSync(join(tmpdir(), 'watch-'));

function run(mode, min, timeout = 100000) {
  const data = join(tmp, mode);
  mkdirSync(data, { recursive: true });
  const env = { ...process.env, XDG_DATA_HOME: data, APPDATA: data, COOP_PORTAL_CFG: join(data, 'portal.cfg'), COOP_PORTAL_LANG: 'en' };
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_watch.gd', '--', mode], { encoding: 'utf8', timeout, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('WATCH '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > min, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('WATCH done failed=0')), lines.slice(-3).join('\n'));
}

test('watch state (watch_state.gd): the status line folded, bounded, redrawn only on a change', { skip, timeout: 120000 }, () => run('state', 10));
test('watch card: the overlay in the game screen, the four states, Close, the ten languages', { skip, timeout: 120000 }, () => run('card', 15));
test('watch card layout: every screen and text size leaves the text box and the controls free, input passes, it closes after the result', { skip, timeout: 320000 }, () => run('layout', 180, 300000));
