// SPDX-License-Identifier: GPL-3.0-or-later

// The portal's game slots and checkpoints end to end (check_slots_checkpoints_real_rom.gd) on a real ROM of every family, hacks included, in TWO portal
// processes over the same folders: slot 1 and the alone slots 2 and 3 (each played, saved and told apart after switching), a portal checkpoint
// ("Save now") that loads back the old state, the app closed and reopened with the slot list, the saves and the checkpoint index intact, a slot
// copied (slot_copy.gd) and one deleted with the files on disk matching. SLOTS_FAMILIES=bpee,rr41 runs some. Skips cleanly without the dumps,
// the bench state or Godot with the built extension.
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
// the START menu per family (as bl4-solo): decimal addresses of the action list, its count, the cursor, the SAVE action id and gSaveAttemptStatus
const FAMILIES = {
  bpee: { base: EMERALD, start: [33781264, 33781263, 33781262, 5, 50356884] },
  bpre: { base: FIRERED, start: [33779958, 33779957, 33779956, 4, 50353184] },
  rr41: { base: FIRERED, start: [33779958, 33779957, 33779956, 4, 50353184], hack: { dir: 'radical-red-4.1', ext: 'ups' } },
};
const only = (process.env.SLOTS_FAMILIES || '').split(',').filter(Boolean);

function patchOf(h) {
  const dir = join(hacksDir(), h.dir);
  const f = existsSync(dir) ? readdirSync(dir).find((x) => x.toLowerCase().endsWith(`.${h.ext}`)) : null;
  return f ? join(dir, f) : '';
}

const ROWS_1 = ['three_slots_listed', 'slot_2_in_the_overworld', 'slot_2_start_save', 'slot_3_in_the_overworld', 'slot_3_starts_from_its_own_save', 'slot_3_a_walk_moves_the_player',
  'slot_3_start_save', 'slot_3_checkpoint_taken', 'slot_3_money_changed_after_the_checkpoint', 'slot_3_checkpoint_loads_the_old_state', 'back_in_slot_2', 'slot_2_shows_its_own_money',
  'slot_2_shows_its_own_place', 'back_in_slot_3', 'slot_3_shows_its_own_money', 'slot_3_shows_its_own_place', 'facts_written'];
const ROWS_2 = ['reopened_slot_list_intact', 'reopened_slot_2_save_same_bytes', 'reopened_slot_3_save_same_bytes', 'reopened_checkpoint_index_same', 'reopened_slot_2_money', 'reopened_slot_3_money',
  'reopened_checkpoint_loads', 'copy_applied', 'copy_bytes_match_the_source', 'copy_money_is_the_source_one', 'delete_slot_3', 'slot_3_save_gone', 'slot_3_checkpoints_gone', 'saves_folder_matches_the_slot_list',
  'sidecar_on_disk_matches'];

for (const [fam, def] of Object.entries(FAMILIES)) {
  if (only.length && !only.includes(fam)) continue;
  const base = existsSync(GODOT) ? findRom(def.base) : null;
  const patch = def.hack ? patchOf(def.hack) : '';
  const local = join(ROOT, `.local-${fam}`);
  const state = join(local, 'states', 'littleroot.ss0');
  const skip = !existsSync(GODOT) ? 'no Godot' : !base ? `no ${def.base.gameCode} dump` : def.hack && !patch ? 'no patch' : !existsSync(state) ? `no bench state for ${fam}` : false;
  test(`${fam}: slots and checkpoints, closed and reopened (check_slots_checkpoints_real_rom.gd)`, { skip, timeout: 1500000 }, () => {
    const scratch = scratchEnv('bl9a');
    try {
      const tmp = dirname(scratch.env.COOP_PORTAL_CFG);
      const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(tmp, 'roms') };
      delete env.COOP_PORTAL_CFG;
      mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
      if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
      // the seed game: the bench saves natively from the Littleroot state (play-alone-seed-game) and every slot starts from that .sav
      const bench = spawnSync('node', ['harness/run.mjs', 'play-alone-seed-game'], { cwd: ROOT, encoding: 'utf8', timeout: 400000, windowsHide: true,
        env: { ...process.env, COOP_LOCAL: local, COOP_ROM: base, ...(patch ? { COOP_PATCH: patch } : {}) } });
      const sav = join(local, 'bl4', 'solo.sav');
      assert.ok(bench.status === 0 && existsSync(sav), `play-alone-seed-game: ${bench.stdout.slice(-1500)}${bench.stderr.slice(-500)}`);
      const [act, cnt, cur, save, stat] = def.start;
      const extra = patch ? [`--patch=${patch}`, `--id=${def.hack.dir}`] : [];
      const facts = join(tmp, 'facts.json');
      for (const [phase, rows] of [[1, ROWS_1], [2, ROWS_2]]) {
        const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_slots_checkpoints_real_rom.gd', '--', `--phase=${phase}`, `--facts=${facts}`, `--rom=${base}`, `--sav=${sav}`,
          `--act=${act}`, `--cnt=${cnt}`, `--cur=${cur}`, `--save=${save}`, `--stat=${stat}`, ...extra], { encoding: 'utf8', timeout: 800000, windowsHide: true, env });
        const text = `${r.stdout}\n${r.stderr}`;
        const lines = text.split('\n').filter((l) => l.startsWith('SLOTS '));
        assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), `phase ${phase}: ${text.slice(-2500)}`);
        assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], `phase ${phase}: ${text.slice(-2500)}`);
        for (const row of rows) assert.ok(lines.some((l) => l.startsWith(`SLOTS ${row}=ok`)), `phase ${phase} ${row}: ${text.slice(-2500)}`);
        assert.ok(lines.some((l) => l.startsWith('SLOTS done failed=0')), `phase ${phase}: ${text.slice(-2500)}`);
        assert.equal(r.status, 0, text.slice(-1500));
      }
    } finally { scratch.cleanup(); }
  });
}
