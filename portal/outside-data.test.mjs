// SPDX-License-Identifier: GPL-3.0-or-later
// Everything the app reads that somebody else wrote (ROM patches, update answers, shared configurations, QR codes, the home network, battle
// pictures, the achievements file) is answered, never a script error, however damaged (check_outside_data.gd). No ROM needed.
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

test('damaged data from outside is answered, not an error', { skip }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'outside-data-'));
  try {
    const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_outside_data.gd', '--', '7'],
      { encoding: 'utf8', timeout: 180000, env: { ...process.env, XDG_DATA_HOME: dir, COOP_PORTAL_CFG: join(dir, 'portal.cfg') } });
    const out = r.stdout + r.stderr;
    const lines = out.split('\n').filter((l) => l.startsWith('OUTSIDE '));
    assert.ok(lines.at(-1)?.startsWith('OUTSIDE done'), out.slice(-3000));
    assert.deepEqual(lines.filter((l) => l.includes('=FAIL')), []);
    assert.deepEqual(out.split('\n').filter((l) => l.includes('SCRIPT ERROR')), []);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
