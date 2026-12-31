// SPDX-License-Identifier: GPL-3.0-or-later

// The mod's own randomizer, shown in the release on the original games and automated end to end (check_randomizer_real_rom.gd): on English Emerald and
// English FireRed the host turns on a few options with a seed in its settings, the Local game starts both seats paired (two real mGBA cores, the real
// Lua clients) and both hold the same randomized tables (the starter species, a wild table, a trainer party), the same spoiler log and the same save
// configuration; with every option off nothing is written; on Radical Red, which has a randomizer of its own, stored options change nothing while "rnd_ours" is off (the game is walked to the overworld and every table equals the title screen's) and change the tables with it on.
// RND_FAMILIES=bpee,rr41 runs some. Skips cleanly without the dumps or Godot with the built extension.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, writeFileSync } from 'node:fs';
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
  bpee: { base: EMERALD, phases: ['on', 'off'] },
  bpre: { base: FIRERED, phases: ['on', 'off'] },
  rr41: { base: FIRERED, phases: ['gated', 'own'], hack: { dir: 'radical-red-4.1', ext: 'ups' } },
};
const only = (process.env.RND_FAMILIES || '').split(',').filter(Boolean);
const ROWS = {
  on: ['rom_ready', 'catalog_has_the_randomizer_keys', 'beta_lists_the_randomizer', 'portal_sends_the_chosen_options', 'shell_enters', 'both_seats_hold_the_seed_save', 'play_together_starts', 'both_games_start_paired', 'both_games_continue_to_the_overworld',
    'both_cores_report_every_table', 'rules_reached_the_guest', 'every_chosen_table_changed_and_the_others_not_in_both_cores', 'both_cores_hold_the_same_tables', 'same_rnd_starters_in_both_cores', 'same_rnd_wild_in_both_cores',
    'same_rnd_trainers_in_both_cores', 'starters_are_not_the_roms', 'same_spoiler_log_in_both_cores', 'same_save_configuration_in_both_cores'],
  off: ['rom_ready', 'catalog_has_the_randomizer_keys', 'beta_lists_the_randomizer', 'portal_sends_the_defaults_with_everything_off', 'shell_enters', 'both_seats_hold_the_seed_save', 'play_together_starts', 'both_games_start_paired', 'both_games_continue_to_the_overworld',
    'both_cores_report_every_table', 'nothing_kept_with_every_option_off', 'save_area_holds_no_option_with_every_option_off', 'no_spoiler_log_with_every_option_off', 'starters_are_the_roms_with_every_option_off', 'rules_are_off_in_both_cores'],
  gated: ['rom_ready', 'catalog_has_the_randomizer_keys', 'selected_game_is_a_hack', 'the_options_the_hack_runs_are_offered', 'portal_sends_the_choice',
    'hack_seed_save_read', 'hack_game_starts', 'hack_game_continues_to_the_overworld', 'hack_game_has_not_started', 'hack_game_received_the_choice', 'hack_game_holds_the_rules_off', 'hack_game_changed_no_mod_table', 'overworld_tables_equal_the_title_ones', 'still_nothing_changed_later'],
  own: ['rom_ready', 'catalog_has_the_randomizer_keys', 'selected_game_is_a_hack', 'the_options_the_hack_runs_are_offered', 'portal_sends_the_choice',
    'hack_seed_save_read', 'hack_game_starts', 'hack_game_continues_to_the_overworld', 'hack_game_has_not_started', 'hack_game_received_the_choice', 'hack_game_holds_the_mods_rules', 'hack_game_changed_the_wild_table', 'hack_save_holds_the_seed'],
};

function patchOf(h) {
  const dir = join(hacksDir(), h.dir);
  const f = existsSync(dir) ? readdirSync(dir).find((x) => x.toLowerCase().endsWith(`.${h.ext}`)) : null;
  return f ? join(dir, f) : '';
}

const facts = (lines) => Object.fromEntries(lines.filter((l) => l.startsWith('RNDF ')).map((l) => { const i = l.indexOf('='); return [l.slice(5, i), l.slice(i + 1)]; }));
const digestOf = (tables, key) => (tables.split(';').find((p) => p.startsWith(`${key}=`)) ?? '').split(':')[1];

for (const [fam, def] of Object.entries(FAMILIES)) {
  if (only.length && !only.includes(fam)) continue;
  const base = existsSync(GODOT) ? findRom(def.base) : null;
  const patch = def.hack ? patchOf(def.hack) : '';
  const skip = !existsSync(GODOT) ? 'no Godot' : !base ? `no ${def.base.gameCode} dump` : def.hack && !patch ? 'no patch' : false;
  test(`${fam}: the randomizer in the release's portal (check_randomizer_real_rom.gd)`, { skip, timeout: 1500000 }, () => {
    {
      if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
      // the seed game: a character standing in the overworld before the first Pokemon (play-alone-seed-game saves it natively from the Littleroot state)
      const local = join(ROOT, `.local-${fam}`);
      const sav = join(local, 'bl4', 'solo.sav');
      if (!existsSync(sav)) {
        const bench = spawnSync('node', ['harness/run.mjs', 'play-alone-seed-game'], { cwd: ROOT, encoding: 'utf8', timeout: 400000, windowsHide: true,
          env: { ...process.env, COOP_LOCAL: local, COOP_ROM: base, ...(patch ? { COOP_PATCH: patch } : {}) } });
        assert.ok(bench.status === 0 && existsSync(sav), `play-alone-seed-game: ${bench.stdout.slice(-1500)}${bench.stderr.slice(-500)}`);
      }
      const extra = patch ? [`--patch=${patch}`, `--id=${def.hack.dir}`] : [];
      const got = {};
      for (const phase of def.phases) {
        // a scratch library and settings of its own per phase: the options the "on" run stored must not reach the "off" one
        const scratch = scratchEnv('fe3');
        const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
        delete env.COOP_PORTAL_CFG;
        mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
        let r;
        try {
          r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_randomizer_real_rom.gd', '--', `--rom=${base}`, `--phase=${phase}`, `--sav=${sav}`, ...extra],
            { encoding: 'utf8', timeout: 600000, windowsHide: true, env });
        } finally { scratch.cleanup(); }
        const text = `${r.stdout}\n${r.stderr}`;
        if (process.env.RND_DUMP) writeFileSync(`${process.env.RND_DUMP}.${fam}.${phase}.log`, text); // the whole run, for a red one
        const lines = text.split('\n').filter((l) => l.startsWith('RND ') || l.startsWith('RNDF '));
        assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), `${phase}: ${text.slice(-2500)}`);
        assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], `${phase}: ${text.slice(-2500)}`);
        for (const row of ROWS[phase]) assert.ok(lines.some((l) => l.startsWith(`RND ${row}=ok`)), `${phase} ${row}: ${text.slice(-2500)}`);
        assert.ok(lines.some((l) => l.startsWith('RND done failed=0')), `${phase}: ${text.slice(-2500)}`);
        assert.equal(r.status, 0, text.slice(-1500));
        got[phase] = facts(lines);
      }
      if (def.phases.includes('own')) {
        // the same stored options with the mod's randomizer on and off: other tables
        for (const key of ['rnd_wild', 'rnd_trainers', 'rnd_abilities']) {
          const d1 = digestOf(got.own['hack.tables'], key), d0 = digestOf(got.gated['hack.tables'], key);
          assert.ok(d1 && d0 && d1 !== d0, `${key}: ${d1} vs ${d0}`);
        }
      }
      if (def.phases.includes('on')) {
        const on = got.on, off = got.off;
        // the two runs show the difference: each table the check names is another table with the options on than with them off, in both cores
        for (const key of ['rnd_starters', 'rnd_wild', 'rnd_trainers']) {
          for (const seat of ['1', '2']) {
            const d1 = digestOf(on[`${seat}.tables`], key), d0 = digestOf(off[`${seat}.tables`], key);
            assert.ok(d1 && d0 && d1 !== d0, `${key} seat ${seat}: ${d1} vs ${d0}`);
          }
        }
        assert.equal(on['1.tables'], on['2.tables'], 'both cores hold the same tables');
        assert.equal(on['1.log'], on['2.log'], 'both cores hold the same spoiler log');
        assert.equal(on.rom_starters, off.rom_starters, 'the ROM file is the same in both runs');
        assert.equal(off['1.log'].split(':')[0], '0', 'no log with everything off');
        assert.ok(off['1.save'] === 'nil' || /^0(,off)+$/.test(off['1.save']), 'the save holds no option');
      }
    }
  });
}
