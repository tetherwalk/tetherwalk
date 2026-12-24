// SPDX-License-Identifier: GPL-3.0-or-later

// Help and about with arrows only, headless: portal/project/tests/check_about_pad.gd. Skips without Godot.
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
const scratch = scratchEnv('about');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('every button of Help and about is reached with arrows', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_about_pad.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.deepEqual(text.split('\n').filter((l) => l.startsWith('ABOUT ')).map((l) => l.split(' ')[1]), ['reached_1280=ok', 'reached_640=ok'], text.slice(-1500));
});
