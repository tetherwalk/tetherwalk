// SPDX-License-Identifier: GPL-3.0-or-later
// A full disk: every write of the portal says so and leaves the old file whole (portal.gd write_whole, write_atomic, can_write).
// The small disk is a tmpfs in a mount namespace of the test's own, so it needs Linux and user namespaces; skipped elsewhere.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot } from '../harness/lib/platform.mjs';

const GODOT = findGodot();
const PROJECT = join(dirname(fileURLToPath(import.meta.url)), 'project');
const MOUNT = 'mount -t tmpfs -o size=64k none "$1"';
const small = (dir, script, ...args) => spawnSync('unshare', ['-rm', 'sh', '-c', `${MOUNT} && ${script}`, 'sh', dir, ...args],
  { encoding: 'utf8', timeout: 120000, env: { ...process.env, XDG_DATA_HOME: join(dir, '..', 'data') } });

test('a full disk is an error and never empties a file that was there', (t) => {
  const root = mkdtempSync(join(tmpdir(), 'full-disk-'));
  const dir = join(root, 'disk');
  mkdirSync(dir);
  try {
    if (small(dir, 'true').status !== 0) return t.skip('no private mounts on this machine');
    if (spawnSync(GODOT, ['--version']).status !== 0) return t.skip('no Godot');
    const r = small(dir, '"$2" --headless --path "$3" --script res://tests/check_full_disk.gd -- "$1"', GODOT, PROJECT);
    const lines = r.stdout.split('\n').filter((l) => l.startsWith('FULL '));
    assert.equal(lines.length, 14, r.stdout + r.stderr);
    assert.deepEqual(lines.filter((l) => !l.endsWith('=ok')), []);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
