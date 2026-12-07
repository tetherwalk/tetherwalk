// SPDX-License-Identifier: GPL-3.0-or-later

// One window, several seats: two seats in one process keep separate values.
// portal/project/tests/check_seats_inprocess.gd runs in Godot (no ROM, no emulation, no window). Skips without Godot.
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
const scratch = scratchEnv('si');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('two seats in one process keep separate statics (check_seats_inprocess.gd)', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_seats_inprocess.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('SI '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.ok(lines.length > 40, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2000));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('SI done') && l.includes(' 0 failed')), lines.slice(-3).join('\n'));
});
