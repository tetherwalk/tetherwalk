// SPDX-License-Identifier: GPL-3.0-or-later

// what a new player must be able to read and reach (setup, empty lobby, Local game pages, dialogs), headless: project/tests/check_portal_look.gd
// runs in Godot on a scratch library (no ROM of a game, no emulation, no window) and prints "LOOK name=ok|FAIL" lines. Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const skip = existsSync(GODOT) ? false : 'no Godot';
const tmp = mkdtempSync(join(tmpdir(), 'look-'));
test.after(() => rmSync(tmp, { recursive: true, force: true }));

test('a new player reads and reaches every screen', { skip, timeout: 300000 }, () => {
  const data = join(tmp, 'data');
  mkdirSync(data, { recursive: true });
  const env = { ...process.env, XDG_DATA_HOME: data, APPDATA: data, COOP_PORTAL_CFG: join(tmp, 'portal.cfg'), COOP_PORTAL_LANG: 'en' };
  delete env.COOP_ROM; delete env.COOP_PATCH;
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_portal_look.gd'], { encoding: 'utf8', timeout: 280000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('LOOK '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2500));
  assert.ok(lines.length > 12, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('LOOK done failed=0')), lines.slice(-3).join('\n'));
});
