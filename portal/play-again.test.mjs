// SPDX-License-Identifier: GPL-3.0-or-later

// "Play again" on a partner of a Local game or a virtual network, headless: portal/project/tests/check_play_again.gd runs the real lobby
// against a host on loopback (no ROM, no emulation) and prints "AGAIN name=ok|FAIL" lines. Skips without Godot.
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
const scratch = scratchEnv('again');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('Play again: straight into the partner\u2019s room, and why not when it cannot be', { skip, timeout: 200000 }, () => {
  const env = { ...scratch.env };
  delete env.COOP_ROM; delete env.COOP_PATCH;
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_play_again.gd'], { encoding: 'utf8', timeout: 180000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('AGAIN '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.length > 20, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.ok(lines.some((l) => l.startsWith('AGAIN done failed=0')), lines.slice(-3).join('\n'));
});
