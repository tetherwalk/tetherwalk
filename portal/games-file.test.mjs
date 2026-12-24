// SPDX-License-Identifier: GPL-3.0-or-later

// Moving every game to another device: portal/project/tests/check_games_file.gd runs in Godot on two scratch devices (no ROM, no
// emulation, no window) and prints "GF name=ok|FAIL" lines. Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('gf');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('games file: full trip, conflicts, failed and cut writes, hostile files', { skip, timeout: 200000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_games_file.gd'], { encoding: 'utf8', timeout: 180000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('GF '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > 25, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
});
