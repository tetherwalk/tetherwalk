// SPDX-License-Identifier: GPL-3.0-or-later

// The badges and team the save list reads from a battery save (portal/project/save_peek.gd): check_save_peek.gd builds saves of both
// layouts and runs in Godot (no ROM, no save file, no window). The offsets and characters the module carries are compared here with the
// game data (lua/data). Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const DATA = join(ROOT, 'lua', 'data');
const GODOT = findGodot();
const scratch = scratchEnv('save-peek');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

// Emerald (bpee) is the data folder's root
const constant = (id, name) => Number(new RegExp(`^\\s*${name} = (\\d+),`, 'm')
  .exec(readFileSync(join(DATA, id === 'bpee' ? '' : id, 'symbols.lua'), 'utf8'))?.[1]);

test('badges and team read from a battery save (check_save_peek.gd)', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_save_peek.gd'],
    { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split(/\r?\n/);
  const checks = lines.filter((l) => l.startsWith('PEEK '));
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.ok(checks.length > 60, `too few checks ran (${checks.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(checks.filter((l) => /=FAIL/.test(l)), []);
  assert.equal(r.status, 0, text.slice(-1500));

  const tables = lines.filter((l) => l.startsWith('TABLE ')).map((l) => /^TABLE (\S+) flags=(\d+) badge1=(\d+)/.exec(l));
  assert.ok(tables.length >= 18, `${tables.length} games`);
  for (const [, id, flags, badge1] of tables) {
    assert.deepEqual({ id, flags: Number(flags), badge1: Number(badge1) }, { id, flags: constant(id, 'SB1_FLAGS'), badge1: constant(id, 'BADGE1_FLAG') });
  }

  const charset = new Map([...readFileSync(join(DATA, 'charset.lua'), 'utf8').matchAll(/^\s*\["(.+?)"\] = 0x([0-9A-F]{2}),/gm)]
    .map((m) => [Number.parseInt(m[2], 16), m[1]]));
  const accents = new Map(lines.filter((l) => l.startsWith('ACCENT ')).map((l) => l.split(' ')).map(([, b, c]) => [Number(b), c]));
  // the ellipsis is punctuation there
  charset.delete(0xb0);
  assert.deepEqual([...accents].sort((a, b) => a[0] - b[0]), [...charset].sort((a, b) => a[0] - b[0]));
});
