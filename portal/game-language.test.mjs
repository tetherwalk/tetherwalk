// SPDX-License-Identifier: GPL-3.0-or-later

// Settings > My game > Game language, headless: portal/project/tests/check_game_language.gd runs in Godot on a scratch library with
// invented images and saves (no ROM, no window) and prints "UI name=ok|FAIL" lines. Skips without Godot.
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
const scratch = scratchEnv('game-language');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('game language: who gets the row, the copy into a free save file, what changes nothing, the screens', { skip, timeout: 240000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_game_language.gd'], { encoding: 'utf8', timeout: 200000, windowsHide: true, env: { ...scratch.env, COOP_PORTAL_LANG: 'en' } });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('UI '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2500));
  assert.ok(lines.length > 30, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('UI done (0 failed)')), lines.slice(-3).join('\n'));
});
