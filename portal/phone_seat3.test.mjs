// SPDX-License-Identifier: GPL-3.0-or-later

import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('together-rule-trainer-sight');
test.after(() => scratch.cleanup());
const skip = !existsSync(GODOT) ? 'no Godot' : false;

test('a phone takes seat 2 or 3, all taken says so, quitting seat 3 relayouts; the Settings third-player row fits (check_phone_seat3.gd)', { skip, timeout: 300000 }, () => {
  const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
  delete env.COOP_PORTAL_CFG;
  mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_phone_seat3.gd'], { encoding: 'utf8', timeout: 280000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('P3 '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
  for (const row of ['seat2_free_phone_is_on_seat_2', 'seat2_pad_phone_starts_on_seat_3', 'all_taken_gives_full', 'quit_seat3_back_to_two_seats', 'third_row_geometry_dark_360x800', 'third_row_geometry_light_1920x1080']) {
    assert.ok(lines.some((l) => l.startsWith(`P3 ${row}=ok`)), `${row}: ${text.slice(-2500)}`);
  }
  assert.ok(lines.some((l) => l.startsWith('P3 done failed=0')), text.slice(-2500));
  assert.equal(r.status, 0, text.slice(-1500));
});
