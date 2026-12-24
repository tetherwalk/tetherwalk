// SPDX-License-Identifier: GPL-3.0-or-later

// The Menu removes a player from a Local game (portal/project/tests/check_remove_player.gd).
//   flock -w 3600 ~/.cache/tetherwalk-godot.lock node --test portal/remove-player.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const GODOT = findGodot();

test('the Menu of a host removes a player', { skip: existsSync(GODOT) ? false : 'no Godot', timeout: 120000 }, () => {
  const scratch = scratchEnv('remove-player');
  const r = spawnSync(GODOT, ['--headless', '--path', join(ROOT, 'portal', 'project'), '--script', 'res://tests/check_remove_player.gd'],
    { env: scratch.env, encoding: 'utf8', timeout: 100000 });
  scratch.cleanup();
  const out = `${r.stdout}${r.stderr}`;
  assert.equal(r.status, 0, out);
  for (const row of ['guest_no_button', 'host_button', 'asks_first', 'no_longer_ready', 'new_code', 'word_made', 'voice_new_code', 'overlay_new_code', 'told', 'notice_text', 'leaves_once', 'offers_menu', 'goes_to_menu', 'found_before', 'old_code_silent', 'pair_alone_silent', 'word_found', 'new_code_found', 'bare_ask_no_word', 'first_word_dies', 'open_room_first', 'word_kept_later', 'others_found', 'ask_without_word', 'ask_with_word', 'answer_gives_word', 'qr_with_word', 'qr_without_word', 'join_stores_word', 'join_replaces_word', 'unanswered_keeps_word', 'answer_without_word_clears', 'rejoin_carries_word']) assert.match(out, new RegExp(`RP ${row}=PASS`));
  assert.doesNotMatch(out, /=FAIL|SCRIPT ERROR|Parse Error/);
});

// The mod on the removed side, driven by standard Lua against the in-memory relay of its own tests: once the app has run
// coop.leave() nothing is retried.
const LUA = ['lua5.4', 'lua'].find((b) => spawnSync(b, ['-v']).status === 0);

test('the removed mod does not go back after the app makes it leave', { skip: LUA ? false : 'no Lua', timeout: 60000 }, () => {
  const r = spawnSync(LUA, [join(ROOT, 'portal', 'project', 'tests', 'removed_client.lua'), join(ROOT, 'lua')], { encoding: 'utf8', timeout: 50000 });
  assert.equal(r.status, 0, `${r.stdout}${r.stderr}`);
});
