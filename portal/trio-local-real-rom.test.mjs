// SPDX-License-Identifier: GPL-3.0-or-later

// The trio on real ROMs of every family through the release's Local game (check_trio_local_real_rom.gd): three seats by the code, the third seat's
// game runs, the trio battle with the live reserve tile, seat 3 dropping and joining again, seat 3 rejoining after its app was closed, seat 3 leaving for a duo.
// Needs the dumps (paths.conf or the environment) and Godot with the built extension; each family skips without its ROM.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts } from '../harness/lib/platform.mjs';
import { findRom, readRoms } from '../tools/story-lib.mjs';
import { hacksDir } from '../tools/report-load.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const EMERALD = readRoms().find((r) => r.id === 'bpee');
const FIRERED = { gameCode: 'BPRE', revision: 0, sha1: '41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc' };
const FAMILIES = {
  bpee: { base: EMERALD },
  bpre: { base: FIRERED },
  rr41: { base: FIRERED, hack: { dir: 'radical-red-4.1', ext: 'ups' } },
};
const only = (process.env.PLAY_FAMILIES || '').split(',').filter(Boolean);

function patchOf(h) {
  const dir = join(hacksDir(), h.dir);
  const f = existsSync(dir) ? readdirSync(dir).find((x) => x.toLowerCase().endsWith(`.${h.ext}`)) : null;
  return f ? join(dir, f) : '';
}

for (const [fam, def] of Object.entries(FAMILIES)) {
  if (only.length && !only.includes(fam)) continue;
  const base = existsSync(GODOT) ? findRom(def.base) : null;
  const patch = def.hack ? patchOf(def.hack) : '';
  const skip = !existsSync(GODOT) ? 'no Godot' : !base ? `no ${def.base.gameCode} dump` : def.hack && !patch ? 'no patch' : false;
  test(`${fam}: trio join, third seat runs, reserve tile, seat 3 drop and rejoin, back to a duo (check_trio_local_real_rom.gd)`, { skip, timeout: 600000 }, () => {
    const scratch = scratchEnv('bl4t');
    try {
      const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
      delete env.COOP_PORTAL_CFG;
      mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
      if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
      const extra = patch ? [`--patch=${patch}`, `--id=${def.hack.dir}`] : [];
      const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_trio_local_real_rom.gd', '--', `--rom=${base}`, ...extra], { encoding: 'utf8', timeout: 560000, windowsHide: true, env });
      const text = `${r.stdout}\n${r.stderr}`;
      const lines = text.split('\n').filter((l) => l.startsWith('TRIO '));
      assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
      assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
      for (const row of ['three_seats_in_room_by_the_code', 'trio_seat_3_frames_advance', 'reserve_tile_takes_the_live_picture', 'seat_3_rejoined_the_room', 'rejoined_seat_3_frames_advance', 'seat_3_rejoins_after_app_restart', 'restarted_seat_3_frames_advance', 'seat_3_removed', 'duo_seat_2_frames_advance', 'duo_still_in_room'])
        assert.ok(lines.some((l) => l.startsWith(`TRIO ${row}=ok`)), `${row}: ${text.slice(-2500)}`);
      assert.ok(lines.some((l) => l.startsWith('TRIO done failed=0')), text.slice(-2500));
      assert.equal(r.status, 0, text.slice(-1500));
    } finally { scratch.cleanup(); }
  });
}
