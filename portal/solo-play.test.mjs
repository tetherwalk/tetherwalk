// SPDX-License-Identifier: GPL-3.0-or-later

// The guest who plays the shared game alone and joins its host again (screens/solo_play.gd). Runs in Godot (no ROM, no window).
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('solo');
test.after(() => scratch.cleanup());

test('playing the shared game alone and joining the host again (check_solo_play.gd)', { skip: existsSync(GODOT) ? false : 'no Godot', timeout: 200000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_solo_play.gd'], { encoding: 'utf8', timeout: 180000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('SOLO '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.ok(lines.length > 5, text.slice(-2000));
  assert.deepEqual(lines.filter((l) => /FAIL/.test(l)), [], text.slice(-2000));
  assert.equal(r.status, 0, text.slice(-1500));
});
