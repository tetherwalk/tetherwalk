// SPDX-License-Identifier: GPL-3.0-or-later

// check_two_players_seats.gd runs in Godot (headless, no ROM). Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('tps');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('check_two_players_seats.gd', { skip, timeout: 150000 }, () => {
  const env = { ...scratch.env, ...ownPorts() };
  delete env.COOP_PORTAL_CFG; // each seat takes its own files, as it does for a player
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_two_players_seats.gd'], { encoding: 'utf8', timeout: 120000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('TPS '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.ok(lines.length > 0, text.slice(-2000));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2000));
  assert.equal(r.status, 0, text.slice(-1500));
});
