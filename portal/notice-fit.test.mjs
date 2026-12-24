// SPDX-License-Identifier: GPL-3.0-or-later

// Every in-game notice, filled with its longest real values, is read whole in the notice bubble: portal/project/tests/check_notice_fit.gd
// paints them on the real game screen (Godot, no ROM, no window) at a phone both ways, a small window and a 1280x800 screen, at every
// notice size. Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('notice-fit');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('every notice is read whole and leaves the keys and the game box free', { skip, timeout: 120000 }, () => {
  const env = scratch.env;
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_notice_fit.gd'], { env, encoding: 'utf8', timeout: 110000 });
  const out = `${r.stdout}\n${r.stderr}`;
  const lines = out.split('\n').filter((l) => /^NF (FAIL|done)|SCRIPT ERROR/.test(l));
  assert.ok(!/SCRIPT ERROR/.test(out), lines.join('\n'));
  assert.equal(r.status, 0, lines.slice(0, 40).join('\n'));
  assert.match(out, /NF done \(0 failed\)/);
});
