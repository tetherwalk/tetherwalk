// SPDX-License-Identifier: GPL-3.0-or-later

// the pick card of a trio battle. check_pick.gd in three modes (state, seats, card); no ROM.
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
const tmp = mkdtempSync(join(tmpdir(), 'tg8a-'));

function run(mode, min) {
  const data = join(tmp, mode);
  mkdirSync(data, { recursive: true });
  const env = { ...process.env, XDG_DATA_HOME: data, APPDATA: data, COOP_PORTAL_CFG: join(data, 'portal.cfg'), COOP_PORTAL_LANG: 'en' };
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_pick.gd', '--', mode], { encoding: 'utf8', timeout: 100000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('PICK '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > min, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('PICK done failed=0')), lines.slice(-3).join('\n'));
}

test('PICK pick state (trio_pick.gd): six press orders, Circle, a busy player, the hand-off, bad messages, the snapshot', { skip, timeout: 120000 }, () => run('state', 50));
test('PICK three fake seats on a fake echo relay: every order for each challenged seat, a Circle, a busy player, a cancel', { skip, timeout: 120000 }, () => run('seats', 100));
test('PICK pick card: three places, the reserve large, the foe "?", touch and pad, the five languages', { skip, timeout: 120000 }, () => run('card', 40));
