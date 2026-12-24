// SPDX-License-Identifier: GPL-3.0-or-later

// The phone seat flow: ONE process with the W shell; a fake phone takes seat 2 (pairing, slot picks,
// pictures to the phone, keys into the seat, phone lost, Disconnect, quit). check_phone_seat.gd. The rows that need a game run only with COOP_ROM.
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
const scratch = scratchEnv('ps');
test.after(() => scratch.cleanup());
const skip = !existsSync(GODOT) ? 'no Godot' : false;

test('a phone takes a seat of the shell: pair, play, lose, disconnect, quit (check_phone_seat.gd)', { skip, timeout: 450000 }, () => {
  const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
  delete env.COOP_PORTAL_CFG; // the hosted seat takes its own files, as it does for a player
  mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
  const withRom = ROM && existsSync(ROM);
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_phone_seat.gd', '--', ...(withRom ? [`--rom=${ROM}`] : [])], { encoding: 'utf8', timeout: 420000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('PS '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
  for (const row of ['no_phone_state_off', 'pairing_state', 'joined_state', 'phone_lost_state', 'disconnect_drops_the_phone', 'quit_state_off']) {
    assert.ok(lines.some((l) => l.startsWith(`PS ${row}=ok`)), `${row}: ${text.slice(-2500)}`);
  }
  if (withRom) for (const row of ['paired_with_seat_1_over_loopback', 'fake_phone_gets_frames', 'phone_keys_reach_the_seat_pad']) assert.ok(lines.some((l) => l.startsWith(`PS ${row}=ok`)), `${row}: ${text.slice(-2500)}`);
  assert.ok(lines.some((l) => l.startsWith('PS done failed=0')), text.slice(-2500));
  assert.equal(r.status, 0, text.slice(-1500));
});

test('a phone that waits or was lost is reached from player 1\'s page again (check_phone_seat_back.gd)', { skip, timeout: 200000 }, () => {
  const env = { ...scratch.env, ...ownPorts() };
  delete env.COOP_PORTAL_CFG;
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_phone_seat_back.gd'], { encoding: 'utf8', timeout: 180000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(text.split('\n').filter((l) => /^PS .*=FAIL/.test(l)), [], text.slice(-2500));
  assert.ok(text.includes('PS done failed=0'), text.slice(-2500));
  assert.equal(r.status, 0, text.slice(-1500));
});
