// SPDX-License-Identifier: GPL-3.0-or-later

// The three chosen starters in the app: portal/project/tests/check_starter_picker.gd runs in Godot (no emulation, no window) and prints
// "PICK name=ok|FAIL" lines. The names come from the ROMs in COOP_ROMS, or from
// files the check makes up. Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('starter-picker');
test.after(() => scratch.cleanup());

test('the starter picker: names, search, repeats, guest, a started game', { skip: existsSync(GODOT) ? false : 'no Godot', timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_starter_picker.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('PICK '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('PICK done failed=0')), text.slice(-1500));
});
