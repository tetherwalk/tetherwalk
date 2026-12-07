// SPDX-License-Identifier: GPL-3.0-or-later

// The pixel-art background (brand study), headless: portal/project/tests/check_backdrop.gd runs in Godot on a scratch folder (no ROM,
// no scene) and prints "BG name=ok|FAIL" lines: which game wears which look, the five looks building and drawing at two sizes, the motion
// limits (one screen pixel per frame for the lattice), the veil, and the animated / still / off modes. Skips without Godot.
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
const scratch = scratchEnv('bg');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('BG background: looks per game, five themes build and draw, motion limits, veil, modes', { skip, timeout: 180000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_backdrop.gd'], { encoding: 'utf8', timeout: 150000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('BG '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.ok(lines.length > 60, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('BG done (0 failed)')), lines.slice(-3).join('\n'));
});
