// SPDX-License-Identifier: GPL-3.0-or-later

// Two players in one window, for real: ONE process, two seats, two real cores, seat 1 hosts a Local
// game on 127.0.0.1 and seat 2 joins it; both must report in_room. check_two_players_play.gd. Needs COOP_ROM and Godot with the built extension.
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
const scratch = scratchEnv('tw');
test.after(() => scratch.cleanup());
const skip = !existsSync(GODOT) ? 'no Godot' : !ROM || !existsSync(ROM) ? 'no COOP_ROM' : false;

test('both seats of the shell pair over 127.0.0.1 in one process (check_two_players_play.gd)', { skip, timeout: 450000 }, () => {
  const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
  delete env.COOP_PORTAL_CFG; // the hosted seat takes its own files, as it does for a player
  mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_two_players_play.gd', '--', `--rom=${ROM}`], { encoding: 'utf8', timeout: 420000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('TW '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
  assert.ok(lines.some((l) => l.startsWith('TW both_seats_in_room=ok')), text.slice(-2500));
  assert.ok(lines.some((l) => l.startsWith('TW done failed=0')), text.slice(-2500));
  assert.equal(r.status, 0, text.slice(-1500));
});
