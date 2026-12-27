// SPDX-License-Identifier: GPL-3.0-or-later

// The setting "Skin tone": a sample beside each choice, the numbers the game uses, kept across a restart.
// portal/project/tests/check_skin_tones.gd runs in Godot (no ROM, no emulation, no window). Skips without Godot.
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
const scratch = scratchEnv("skin-tones");
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('the setting "Skin tone": samples, numbers and memory (check_skin_tones.gd)', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_skin_tones.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('SKT '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.ok(lines.length > 18, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2000));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('SKT done') && l.includes('failed=0')), lines.slice(-3).join('\n'));
});
