// SPDX-License-Identifier: GPL-3.0-or-later
// A damaged or hand-edited settings file (values of any type, or not a settings file at all) never stops the app: it starts and Settings opens
// without a script error (check_settings_junk.gd). No ROM needed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const GODOT = findGodot();
const PROJECT = join(dirname(fileURLToPath(import.meta.url)), 'project');
const skip = spawnSync(GODOT, ['--version']).status === 0 ? false : 'no Godot';

test('junk in the settings file is replaced by the defaults, not an error', { skip }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'settings-junk-'));
  try {
    const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_settings_junk.gd', '--', '7'],
      { encoding: 'utf8', timeout: 180000, env: { ...process.env, XDG_DATA_HOME: dir, COOP_PORTAL_CFG: join(dir, 'portal.cfg') } });
    const out = r.stdout + r.stderr;
    const lines = out.split('\n').filter((l) => l.startsWith('JUNK '));
    assert.equal(lines.length, 5, out.slice(-3000));
    assert.deepEqual(lines.filter((l) => l.includes('=FAIL')), []);
    assert.deepEqual(out.split('\n').filter((l) => l.includes('SCRIPT ERROR')), []);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
