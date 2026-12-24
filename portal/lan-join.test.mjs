// SPDX-License-Identifier: GPL-3.0-or-later

// The Local game's join on a home router and on the host phone's own hotspot, headless:
// portal/project/tests/check_lan_join.gd runs in Godot with a stand-in for the Android plugin, a relay on this machine as the host and its
// LAN discovery beacon on loopback, and prints "LANJOIN name=ok|FAIL" lines. Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('lanjoin');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('Local game join: the host is found on a home router Wi-Fi, the hotspot path still goes to the gateway', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_lan_join.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: { ...scratch.env, COOP_PORTAL_LANG: 'en' } });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('LANJOIN '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > 25, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('LANJOIN done failed=0')), lines.slice(-3).join('\n'));
});

test('Local game over a virtual network: TCP when UDP is blocked, why a join failed, the pasted link, Continue at a new address', { skip, timeout: 200000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_lan_far.gd'], { encoding: 'utf8', timeout: 180000, windowsHide: true, env: { ...scratch.env, COOP_PORTAL_LANG: 'en' } });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('LANFAR '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('LANFAR done failed=0')), lines.slice(-3).join('\n'));
});

test('Local game, leaving and coming back: the host keeps its code while the app stays open, a new app is found by the pair', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_lan_return.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: { ...scratch.env, COOP_PORTAL_LANG: 'en' } });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('LANRETURN '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('LANRETURN done failed=0')), lines.slice(-3).join('\n'));
});

test('Local game with the host\u2019s phone asleep or behind another app: the screen stays on, the joiner is told, the search goes on', { skip, timeout: 200000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_host_away.gd'], { encoding: 'utf8', timeout: 180000, windowsHide: true, env: { ...scratch.env, COOP_PORTAL_LANG: 'en' } });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('HOSTAWAY '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('HOSTAWAY done failed=0')), lines.slice(-3).join('\n'));
});
