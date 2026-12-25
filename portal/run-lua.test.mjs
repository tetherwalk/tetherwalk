// SPDX-License-Identifier: GPL-3.0-or-later

// The code the app sends to a running game (MgbaCore.run_lua) leaves nothing behind, however long the session: check_run_lua.gd in
// Godot, no ROM, no window. Skips without Godot or the built extension.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('run-lua');
test.after(() => scratch.cleanup());
const BIN = join(PROJECT, 'bin');
const built = existsSync(BIN) && readdirSync(BIN).some((f) => /mgba_godot.*\.(so|dll|dylib)$/.test(f));
const skip = !existsSync(GODOT) ? 'no Godot' : !built ? 'the portal extension is not built (sh portal/build.sh)' : false;

test('code sent to a running game leaves nothing in memory', { skip }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_run_lua.gd'],
    { encoding: 'utf8', timeout: 120000, env: { ...process.env, ...scratch.env } });
  const out = `${r.stdout}\n${r.stderr}`;
  const lines = out.split('\n').filter((l) => l.startsWith('RUNLUA '));
  assert.deepEqual(lines.filter((l) => l.includes('=FAIL')), [], out);
  assert.ok(!out.includes('SCRIPT ERROR'), out);
  assert.ok(lines.includes('RUNLUA done') && lines.filter((l) => l.includes('=ok')).length >= 15, out);
});
