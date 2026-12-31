// SPDX-License-Identifier: GPL-3.0-or-later

// Watching the partner's battle: check_watch.gd in four modes (state, channel, card, layout), and check_share_sign.gd (one's own screen leaves only while
// the player can see that it does). No ROM.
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

function run(mode, min, timeout = 100000, check = 'check_watch', tag = 'WATCH') {
  const data = join(tmp, mode);
  mkdirSync(data, { recursive: true });
  const env = { ...process.env, XDG_DATA_HOME: data, APPDATA: data, COOP_PORTAL_CFG: join(data, 'portal.cfg'), COOP_PORTAL_LANG: 'en' };
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', `res://tests/${check}.gd`, '--', mode], { encoding: 'utf8', timeout, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith(`${tag} `));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > min, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith(`${tag} done failed=0`)), lines.slice(-3).join('\n'));
}

test('watch state (watch_state.gd): the status line folded, bounded, redrawn only on a change', { skip, timeout: 120000 }, () => run('state', 10));
test('the channel of a shared screen: one picture on its way, a slow line, a flooding server; a battle of three waits for nobody', { skip, timeout: 80000 }, () => run('channel', 15, 60000));
test('watch card: the overlay in the game screen, the four states, Close, the ten languages', { skip, timeout: 120000 }, () => run('card', 15));
test('watch card layout: every screen and text size leaves the text box and the controls free, input passes, it closes after the result', { skip, timeout: 320000 }, () => run('layout', 180, 300000));
test('the sign of a shared screen: a second before the first picture, three after the last, nothing while it is hidden or through an older relay', { skip, timeout: 120000 },
  () => run('sign', 25, 100000, 'check_share_sign', 'SHARE'));
test('a shared screen whose other end stops reading: the app goes on and closes at once', { skip, timeout: 80000 }, () => run('stuck', 5, 60000, 'check_share_sign', 'SHARE'));
