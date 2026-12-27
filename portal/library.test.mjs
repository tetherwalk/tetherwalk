// SPDX-License-Identifier: GPL-3.0-or-later
// The library (borders) and the picture filters: store, import limits against hostile files, layout, "off = nothing changes" and the
// screen reached from Settings (check_library.gd). No ROM needed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const GODOT = process.env.GODOT || 'godot';
const PROJECT = join(dirname(fileURLToPath(import.meta.url)), 'project');
const skip = spawnSync(GODOT, ['--version']).status === 0 ? false : 'no Godot';

test('library store, border import, layout and screen', { skip }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'library-'));
  try {
    const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_library.gd'],
      // In English whatever the system speaks: the checks compare the app's English sentences.
      { encoding: 'utf8', timeout: 180000, env: { ...process.env, COOP_PORTAL_LANG: 'en', XDG_DATA_HOME: dir, COOP_PORTAL_CFG: join(dir, 'portal.cfg') } });
    const out = r.stdout + r.stderr;
    const lines = out.split('\n').filter((l) => l.startsWith('LIB '));
    assert.deepEqual(lines.filter((l) => l.includes('=FAIL')), []);
    assert.ok(out.includes('LIB done'), out.slice(-3000));
    assert.deepEqual(out.split('\n').filter((l) => l.includes('SCRIPT ERROR')), []);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});
