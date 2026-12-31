// SPDX-License-Identifier: GPL-3.0-or-later

// "Your partner is waiting", headless: portal/project/tests/check_friend_waiting.gd runs in Godot (no ROM, no scene) against a
// stand-in server and prints "FW name=ok|FAIL" lines. The real server's answer is in server/pairkey.test.mjs. Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('fw');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';
test('friend waiting: who is asked, the answers, an older and a silent server', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_friend_waiting.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('FW '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.deepEqual(lines.filter((l) => l.includes('=FAIL')), []);
  assert.ok(lines.some((l) => l.startsWith('FW done (0 failed)')), text.slice(-2000));
});
