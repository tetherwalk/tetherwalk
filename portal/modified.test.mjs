// SPDX-License-Identifier: GPL-3.0-or-later

// Modified games (play alone): portal/project/tests/check_modified.gd runs in Godot (no game ROM, no window) on images it builds
// itself. Skips without Godot or the built extension.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('modified');
test.after(() => scratch.cleanup());
const BIN = join(PROJECT, 'bin');
const built = existsSync(BIN) && readdirSync(BIN).some((f) => /mgba_godot.*\.(so|dll|dylib)$/.test(f));
const skip = !existsSync(GODOT) ? 'no Godot' : !built ? 'the portal extension is not built (sh portal/build.sh)' : false;

test('modified games: what is taken and refused, own saves, the plain core (check_modified.gd)', { skip, timeout: 240000 }, () => {
  const env = scratch.env;
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_modified.gd'], { encoding: 'utf8', timeout: 200000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('MODS '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-3000));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2000));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.length > 35, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
});
