// SPDX-License-Identifier: GPL-3.0-or-later

// Three real cores in one window: ONE process, the shell with three seats, three mGBA cores on the
// same ROM, seats 1 and 2 in the host Local room (seat 3 is refused: a known product gap, see the notes), frames advancing on each, and a trio battle (two big tiles + the reserve tile fed from the live core).
// check_three_cores.gd. Needs COOP_ROM and Godot with the built extension; skipped without them, like the other game checks.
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
const scratch = scratchEnv('t3');
test.after(() => scratch.cleanup());
const skip = !existsSync(GODOT) ? 'no Godot' : !ROM || !existsSync(ROM) ? 'no COOP_ROM' : false;

test('three seats, three cores, one room, frames on all, a trio battle with the live reserve tile (check_three_cores.gd)', { skip, timeout: 450000 }, () => {
  const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
  delete env.COOP_PORTAL_CFG; // the hosted seats take their own files, as they do for a player
  mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_three_cores.gd', '--', `--rom=${ROM}`], { encoding: 'utf8', timeout: 420000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('T3 '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
  for (const row of ['seats_1_and_2_in_room', 'all_three_seats_in_room', 'three_distinct_cores_one_process', 'seat_1_frames_advance', 'seat_2_frames_advance', 'seat_3_frames_advance', 'seat_3_frames_keep_advancing', 'battle_is_two_big_tiles_and_the_reserve_tile', 'reserve_tile_takes_the_live_picture', 'reserve_tile_keeps_being_fed_as_the_game_runs', 'quit_both_released_the_locks'])
    assert.ok(lines.some((l) => l.startsWith(`T3 ${row}=ok`)), `${row}: ${text.slice(-2500)}`);
  assert.ok(lines.some((l) => l.startsWith('T3 done failed=0')), text.slice(-2500));
  assert.equal(r.status, 0, text.slice(-1500));
});
