// SPDX-License-Identifier: GPL-3.0-or-later

// A game whose connection was closed by the other side goes on: check_dead_socket.gd in Godot, no ROM, no window. Skips without Godot
// or the built extension.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const PROJECT = join(resolve(dirname(fileURLToPath(import.meta.url)), '..'), 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('dead-socket');
test.after(() => scratch.cleanup());
const BIN = join(PROJECT, 'bin');
const built = existsSync(BIN) && readdirSync(BIN).some((f) => /mgba_godot.*\.(so|dll|dylib)$/.test(f));
const skip = !existsSync(GODOT) ? 'no Godot' : !built ? 'the portal extension is not built (sh portal/build.sh)' : false;

test('a write to a connection the other side closed does not end the app', { skip }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_dead_socket.gd'],
    { encoding: 'utf8', timeout: 120000, env: { ...process.env, ...scratch.env } });
  const out = `${r.stdout}\n${r.stderr}`;
  assert.equal(r.signal, null, `the app was ended by ${r.signal}\n${out}`);
  const lines = out.split('\n').filter((l) => l.startsWith('DEADSOCKET '));
  assert.deepEqual(lines.filter((l) => l.includes('=FAIL')), [], out);
  assert.ok(!out.includes('SCRIPT ERROR'), out);
  assert.ok(lines.includes('DEADSOCKET done') && lines.filter((l) => l.includes('=ok')).length === 6, out);
});
