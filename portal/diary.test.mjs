// SPDX-License-Identifier: GPL-3.0-or-later

// The adventure diary (portal/project/session_diary.gd): check_diary.gd builds saves of every layout and runs in Godot (no ROM, no
// save file, no window). Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url))), 'project');
const GODOT = findGodot();
const scratch = scratchEnv('diary');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('the adventure diary: sessions, its file and the save files (check_diary.gd)', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_diary.gd'],
    { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const checks = text.split(/\r?\n/).filter((l) => l.startsWith('DIARY '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.ok(checks.length > 40, `too few checks ran (${checks.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(checks.filter((l) => /=FAIL/.test(l)), []);
  assert.equal(r.status, 0, text.slice(-1500));
});
