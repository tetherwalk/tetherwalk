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
const ROM = process.env.COOP_ROM || '';
const scratch = scratchEnv('n12');
test.after(() => scratch.cleanup());
const skip = !existsSync(GODOT) ? 'no Godot' : false;

function run(kase, rows, extra = []) {
  const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
  delete env.COOP_PORTAL_CFG; // the hosted seats take their own files, as they do for a player
  mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_seat_audit_probes.gd', '--', `--case=${kase}`, ...extra], { encoding: 'utf8', timeout: 240000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('N12 '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
  for (const row of rows) assert.ok(lines.some((l) => l.startsWith(`N12 ${row}=ok`)), `${row}: ${text.slice(-2500)}`);
  assert.ok(lines.some((l) => l.startsWith('N12 done failed=0')), text.slice(-2500));
}

test('S1: no phone player while this device plays a game it does not host (check_seat_audit_probes.gd s1)', { skip, timeout: 260000 }, () => {
  run('s1', ['s1_no_hosted_game_refused', 's1_reason_text', 's1_no_shell_opened']);
});

test('S4: a seat\'s pad change, deferred refill and dialog entrance keep that seat (check_seat_audit_probes.gd s4)', { skip, timeout: 260000 }, () => {
  run('s4', ['s4_pad_change_keeps_seat2_language', 's4_pad_change_keeps_seat2_window_number', 's4_seat_restored_after_pad_change',
    's4_overlays_reset_refills_in_seat2_language', 's4_dialog_uses_seat2_reduce_motion']);
});

test('S3: the phone on seat 3 starts the three seats together (check_seat_audit_probes.gd s3)', { skip: skip || (!ROM || !existsSync(ROM) ? 'no COOP_ROM' : false), timeout: 260000 }, () => {
  run('s3', ['s3_phone_takes_seat3', 's3_phone_joined', 's3_seat1_picks_first', 's3_three_seats_in_room', 's3_every_seat_has_a_slot'], [`--rom=${ROM}`]);
});
