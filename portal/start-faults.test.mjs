// SPDX-License-Identifier: GPL-3.0-or-later

// Unreadable and unwritable files around a game's start (portal/project/tests/check_start_faults.gd, Godot, no ROM). Skips without Godot.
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
const scratch = scratchEnv('sf');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('a file that cannot be read or written is never taken for damaged (check_start_faults.gd)', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_start_faults.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('SF '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2000));
  assert.ok(lines.includes('SF done failed=0'), text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
});
