// SPDX-License-Identifier: GPL-3.0-or-later

// Runs the phone server's Godot check (portal/project/tests/check_phone.gd) headless and asserts every named check passes: the pure handle() (token, code,
// Host, Origin, private-peer filter, one phone per seat), the framing and the QR screen. Sockets bind 127.0.0.1 only.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { findGodot, ownPorts } from '../harness/lib/platform.mjs';
import { scratchEnv } from '../harness/lib/platform.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const godot = findGodot();

test('phone server checks pass headless', { skip: !godot && 'no Godot on this machine', timeout: 180_000 }, () => {
  const r = spawnSync(godot, ['--headless', '--path', join(here, 'project'), '--script', 'res://tests/check_phone.gd'],
    { encoding: 'utf8', windowsHide: true, timeout: 150_000, env: { ...process.env, ...scratchEnv('phone-test').env, ...ownPorts(), COOP_PORTAL_LANG: 'en' } });
  const lines = (r.stdout ?? '').split('\n').filter((l) => l.startsWith('PHONE '));
  const bad = lines.filter((l) => /=FAIL/.test(l));
  assert.deepEqual(bad, []);
  for (const name of ['handle_host_must_be_exactly_ip_port', 'upgrade_needs_the_exact_origin', 'handle_public_peer_refused', 'socket_second_phone_503', 'hello_third_wrong_code_renews_it', 'socket_good_token_connects', 'page_every_file_is_served_from_res_phone', 'key_known_rejoins', 'key_dies_with_disconnect', 'rejoin_after_silence_replaces_the_dead_socket', 'seat_ors_the_phone_keys_in', 'seat_phone_start_select_reach_the_menu_combo'])
    assert.ok(lines.some((l) => l.startsWith(`PHONE ${name}=ok`)), `${name} did not run or failed`);
  assert.ok(lines.some((l) => l === 'PHONE done failed=0'));
});
