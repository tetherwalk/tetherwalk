// SPDX-License-Identifier: GPL-3.0-or-later

// The streamer side of the release end to end on a REAL ROM (check_streamer_real_rom.gd): the Pokelink WebSocket of the portal serves the
// party the game holds (species, level, HP of the lead, read by a raw v2 client) and follows a change in the game's RAM; an achievement the
// game's client unlocks reaches the store, the Achievements screen lists it and a store read back from its file still has it; the streamer
// panel is built with the real feed; and a partner seat joins in the one-window shell with both seats' frames advancing and no script
// error. STREAMER_FAMILIES=bpee,rr41 runs some. Needs the dumps and Godot with the built extension; skips cleanly without them.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts } from '../harness/lib/platform.mjs';
import { findRom, readRoms } from '../tools/story-lib.mjs';
import { savPartyCount } from './streamer-seed-sav.mjs';
import { hacksDir } from '../tools/report-load.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const EMERALD = readRoms().find((r) => r.id === 'bpee');
const FIRERED = { gameCode: 'BPRE', revision: 0, sha1: '41cb23d8dccc8ebd7c649cd8fbb58eeace6e2fdc' };
const LEAFGREEN = readRoms().find((r) => r.id === 'bpge');
const FAMILIES = {
  bpee: { base: EMERALD },
  bpre: { base: FIRERED },
  bpge: { base: LEAFGREEN },
  rr41: { base: FIRERED, hack: { dir: 'radical-red-4.1', ext: 'ups' } },
};
const only = (process.env.STREAMER_FAMILIES || 'bpee,bpre').split(',').filter(Boolean);

function patchOf(h) {
  const dir = join(hacksDir(), h.dir);
  const f = existsSync(dir) ? readdirSync(dir).find((x) => x.toLowerCase().endsWith(`.${h.ext}`)) : null;
  return f ? join(dir, f) : '';
}

for (const [fam, def] of Object.entries(FAMILIES)) {
  if (!only.includes(fam)) continue;
  const base = existsSync(GODOT) ? findRom(def.base) : null;
  const patch = def.hack ? patchOf(def.hack) : '';
  const local = join(ROOT, `.local-${fam}`);
  const state = join(local, 'states', 'littleroot.ss0');
  const skip = !existsSync(GODOT) ? 'no Godot' : !base ? `no ${def.base.gameCode} dump` : def.hack && !patch ? 'no patch' : !existsSync(state) ? `no bench state for ${fam}` : false;
  test(`${fam}: Pokelink feed, achievements, streamer panel, one window (check_streamer_real_rom.gd)`, { skip, timeout: 900000 }, () => {
    const scratch = scratchEnv('bl9c');
    try {
      const env = { ...scratch.env, ...ownPorts(), COOP_PORTAL_ROMS: join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms') };
      delete env.COOP_PORTAL_CFG;
      mkdirSync(env.COOP_PORTAL_ROMS, { recursive: true });
      if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
      // the seed game: a native save of a character that already has its starter (portal/streamer-seed-game.mjs, from the bench's Route 102 state);
      // reused when it is already on disk
      const sav = join(local, 'bl9', 'solo.sav');
      // (a cached seed saved with an empty party, from a run starved of CPU, is thrown away and rebuilt; the seed refuses to write one)
      if (existsSync(sav) && savPartyCount(sav, base) < 1) rmSync(sav);
      for (let attempt = 0; !existsSync(sav); attempt++) {
        const seed = spawnSync('node', ['portal/streamer-seed-game.mjs'], { cwd: ROOT, encoding: 'utf8', timeout: 400000, windowsHide: true,
          env: { ...process.env, COOP_LOCAL: local, COOP_ROM: base, ...(patch ? { COOP_PATCH: patch } : {}) } });
        if (seed.status === 0 && existsSync(sav)) break;
        assert.ok(attempt < 1, `seed: ${seed.stdout.slice(-1500)}${seed.stderr.slice(-500)}`);
      }
      const extra = patch ? [`--patch=${patch}`, `--id=${def.hack.dir}`] : [];
      const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_streamer_real_rom.gd', '--', `--rom=${base}`, `--sav=${sav}`, ...extra],
        { encoding: 'utf8', timeout: 800000, windowsHide: true, env });
      const text = `${r.stdout}\n${r.stderr}`;
      if (process.env.STREAMER_LOG) writeFileSync(`${process.env.STREAMER_LOG}.${fam}.log`, text); // the whole run, for a look
      const lines = text.split('\n').filter((l) => l.startsWith('STREAMER '));
      assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
      assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
      for (const row of ['ws_connects_and_handshakes', 'ws_serves_a_party', 'ws_lead_level_is_the_games', 'ws_lead_hp_is_the_games', 'ws_follows_a_party_change',
        'portal_feed_agrees_with_the_socket', 'panel_lead_follows_the_game', 'an_achievement_reached_the_store', 'screen_lists_it_unlocked', 'restart_reads_the_file',
        'restart_screen_lists_it_unlocked', 'the_partner_joined', 'one_window_seat_1_frames_advance', 'one_window_seat_2_frames_advance', 'panel_still_built_in_the_pair_game'])
        assert.ok(lines.some((l) => l.startsWith(`STREAMER ${row}=ok`)), `${row}: ${text.slice(-2500)}`);
      assert.ok(lines.some((l) => l.startsWith('STREAMER done failed=0')), text.slice(-2500));
      assert.equal(r.status, 0, text.slice(-1500));
    } finally { scratch.cleanup(); }
  });
}
