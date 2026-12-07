// SPDX-License-Identifier: GPL-3.0-or-later

// The device smoke's launch flag (portal/project/smoke.gd) is read only when asked for. Runs in Godot (no ROM, no window).
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { mainSource } from './main_source.mjs';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('smk');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('the smoke flag is read only when asked for (check_smoke.gd)', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_smoke.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('SMK '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /FAIL/.test(l)), [], text.slice(-2000));
  assert.ok(lines.some((l) => l.includes('done 0 failed')), text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
});

test('main.gd reaches the smoke entry only through smoke.gd and its known actions', () => {
  const src = mainSource();
  assert.equal((src.match(/Smoke\.action\(/g) || []).length, 1);
  assert.match(src, /var act := Smoke\.action\(OS\.get_cmdline_user_args\(\) \+ OS\.get_cmdline_args\(\)\)[^\n]*\n(?:\tif act != "":[^\n]*\n(?:\t\t[^\n]*\n)+)?\tif act == "pad-probe":\n\t\t_smoke_pads\([^\n]*\n\t\treturn\n\tif act == "cp-make" or act == "cp-load":\n\t\t_smoke_cp\(act, [^\n]*\n\t\treturn\n\tif act == "voice-perm":\n\t\t_smoke_voice\([^\n]*\n\t\treturn\n\tif act == "my-games":\n\t\t_smoke_my_games\(\)\n\t\treturn\n\tif act == "save-make" or act == "save-resume":\n\t\t_smoke_save\(act, [^\n]*\n\t\treturn\n\tif act != "local-host":\n\t\treturn/);
  assert.equal((src.match(/_smoke_entry\(\)/g) || []).length, 2); // the call at the end of _ready and its definition
});

test('the smoke key override is inert unless a smoke action set it (-1)', () => {
  const src = mainSource();
  assert.match(src, /var _smoke_keys := -1/);
  assert.match(src, /if _smoke_keys >= 0:[^\n]*\n\t\tmask = _smoke_keys\n\tcore\.set_keys\(mask\)/);
  assert.equal((src.match(/_smoke_keys = (?!-1)/g) || []).length, 4); // only _smoke_press (set and release) and the 0 resets in _smoke_save and _smoke_cp
});
