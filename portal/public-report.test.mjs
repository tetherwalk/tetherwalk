// SPDX-License-Identifier: GPL-3.0-or-later

// The public report (portal/project/report_public.gd): the scrubbing of a sample log (each kind of private data), the settings kept, the text's
// shape and size, and that no save bytes can get in. Runs portal/project/tests/check_public_report.gd headless in Godot (no ROM, no emulation).
// Skips without Godot.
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
const tmp = mkdtempSync(join(tmpdir(), 'pr-'));
test.after(() => rmSync(tmp, { recursive: true, force: true }));

test('public report: scrubbing, settings, shape, no save bytes', { skip, timeout: 300000 }, () => {
  const data = join(tmp, 'data');
  mkdirSync(data, { recursive: true });
  const env = { ...process.env, XDG_DATA_HOME: data, APPDATA: data, COOP_PORTAL_LANG: 'en' };
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_public_report.gd'], { encoding: 'utf8', timeout: 280000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('PR '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2500));
  assert.ok(lines.length > 60, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-3000));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('PR done failed=0')), lines.slice(-3).join('\n'));
});
