// SPDX-License-Identifier: GPL-3.0-or-later

// Already patched ROM hacks that are not byte for byte the official one: portal/project/tests/check_rr_copies.gd runs in Godot on
// images it makes up (no game ROM, no window). Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('rr-copies');
test.after(() => scratch.cleanup());
const skip = !existsSync(GODOT) ? 'no Godot' : false;

test('trimmed and header-changed copies are the official hack, anything else is not (check_rr_copies.gd)', { skip, timeout: 240000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_rr_copies.gd'], { encoding: 'utf8', timeout: 200000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('RRC '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-3000));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2000));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.length > 20, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
});
