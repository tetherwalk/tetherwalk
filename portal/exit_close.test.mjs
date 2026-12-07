// SPDX-License-Identifier: GPL-3.0-or-later

// Runs portal/project/tests/check_exit_close.gd headless: after the app's _close() no frame touches the unloaded core and the phone
// server is never handed a null picture (the "Invalid image" error and script error printed at quit with a phone connected).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { findGodot } from '../harness/lib/platform.mjs';
import { scratchEnv } from '../harness/lib/platform.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const godot = findGodot();

test('closing the app leaves the core and the phone alone', { skip: !godot && 'no Godot on this machine', timeout: 180_000 }, () => {
  const r = spawnSync(godot, ['--headless', '--path', join(here, 'project'), '--script', 'res://tests/check_exit_close.gd'],
    { encoding: 'utf8', windowsHide: true, timeout: 150_000, env: { ...process.env, ...scratchEnv('exit-close-test').env, COOP_PORTAL_LANG: 'en' } });
  const out = `${r.stdout ?? ''}\n${r.stderr ?? ''}`;
  const lines = out.split('\n').filter((l) => l.startsWith('EXIT '));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), []);
  assert.ok(lines.some((l) => l === 'EXIT done failed=0'), out.slice(-600));
  assert.ok(!/Invalid image|SCRIPT ERROR/.test(out), out.slice(-600));
});
