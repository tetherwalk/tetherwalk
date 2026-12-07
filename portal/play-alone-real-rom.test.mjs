// SPDX-License-Identifier: GPL-3.0-or-later

// "Play alone" through the portal (check_play_alone_real_rom.gd) on a real ROM of every family: a game that starts and plays, "Save now" and the
// game's own START > SAVE with no partner refusal, the portal closed and reopened with the save read back from the game's RAM, and going to
// find a partner with the save kept. PLAY_FAMILIES=bpee,rr41 runs some. Needs the dumps and Godot with the built extension.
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
// the START menu per family: decimal addresses of the action list, its count, the cursor, the SAVE action id and gSaveAttemptStatus
const FAMILIES = {
  bpee: { base: EMERALD, start: [33781264, 33781263, 33781262, 5, 50356884] },
  bpre: { base: FIRERED, start: [33779958, 33779957, 33779956, 4, 50353184] },
  rr41: { base: FIRERED, start: [33779958, 33779957, 33779956, 4, 50353184], hack: { dir: 'radical-red-4.1', ext: 'ups' } },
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
  const local = join(ROOT, `.local-${fam}`);
  const state = join(local, 'states', 'littleroot.ss0');
  const skip = !existsSync(GODOT) ? 'no Godot' : !base ? `no ${def.base.gameCode} dump` : def.hack && !patch ? 'no patch' : !existsSync(state) ? `no bench state for ${fam}` : false;
  test(`${fam}: play alone, save, reopen, find a partner (check_play_alone_real_rom.gd)`, { skip, timeout: 900000 }, () => {
    const scratch = scratchEnv('bl4s');
    try {
      const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
      delete env.COOP_PORTAL_CFG;
      mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
      if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
      // the seed game: the bench saves natively from the Littleroot state (play-alone-seed-game) and the portal slot continues from that .sav
      const bench = spawnSync('node', ['harness/run.mjs', 'play-alone-seed-game'], { cwd: ROOT, encoding: 'utf8', timeout: 400000, windowsHide: true,
        env: { ...process.env, COOP_LOCAL: local, COOP_ROM: base, ...(patch ? { COOP_PATCH: patch } : {}) } });
      const sav = join(local, 'bl4', 'solo.sav');
      assert.ok(bench.status === 0 && existsSync(sav), `play-alone-seed-game: ${bench.stdout.slice(-1500)}${bench.stderr.slice(-500)}`);
      const [act, cnt, cur, save, stat] = def.start;
      const extra = patch ? [`--patch=${patch}`, `--id=${def.hack.dir}`] : [];
      const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_play_alone_real_rom.gd', '--', `--rom=${base}`, `--sav=${sav}`,
        `--act=${act}`, `--cnt=${cnt}`, `--cur=${cur}`, `--save=${save}`, `--stat=${stat}`, ...extra], { encoding: 'utf8', timeout: 800000, windowsHide: true, env });
      const text = `${r.stdout}\n${r.stderr}`;
      const lines = text.split('\n').filter((l) => l.startsWith('ALONE '));
      assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
      assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
      for (const row of ['alone_in_the_overworld', 'alone_a_walk_moves_the_player', 'save_now_took_the_checkpoint', 'save_now_no_refusal', 'start_save_works_alone', 'the_game_save_is_on_disk',
        'reopened_continues_to_the_overworld', 'reopened_money_is_the_saved_one', 'the_partner_joined', 'pair_game_runs_with_the_solo_save'])
        assert.ok(lines.some((l) => l.startsWith(`ALONE ${row}=ok`)), `${row}: ${text.slice(-2500)}`);
      assert.ok(lines.some((l) => l.startsWith('ALONE done failed=0')), text.slice(-2500));
      assert.equal(r.status, 0, text.slice(-1500));
    } finally { scratch.cleanup(); }
  });
}
