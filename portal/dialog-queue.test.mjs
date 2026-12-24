// SPDX-License-Identifier: GPL-3.0-or-later

// The queue of question dialogs, headless: portal/project/tests/check_dialog_queue.gd. Skips without Godot.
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
const scratch = scratchEnv('dq');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';

test('a queued question whose screen is gone is never shown', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_dialog_queue.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.deepEqual(text.split('\n').filter((l) => l.startsWith('DQ ')), ['DQ owner_gone=ok', 'DQ next_shown=ok', 'DQ after_owner_left=ok', 'DQ freed_in_line_is_passed_over=ok', 'DQ list_focus_seen=ok',
    'DQ text_content_is_read_with_keys=ok'], text.slice(-1500));
});
