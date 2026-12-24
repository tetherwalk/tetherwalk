// SPDX-License-Identifier: GPL-3.0-or-later

// The invitation link of an online room, headless: portal/project/tests/check_invite_link.gd runs in Godot (no ROM, no scene)
// and prints "INV name=ok|FAIL" lines. Skips without Godot. The website's address is pinned to the one the web project keeps.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('inv');
test.after(() => scratch.cleanup());
const skip = existsSync(GODOT) ? false : 'no Godot';
const WEB = join(ROOT, 'web', 'src', 'site', 'paths.js');

test('invite link: the site address is the website\'s own', { skip: existsSync(WEB) ? false : 'no web project in this tree' }, () => {
  const site = /const SITE := "([^"]+)"/.exec(readFileSync(join(PROJECT, 'invite_link.gd'), 'utf8'))[1];
  assert.ok(readFileSync(WEB, 'utf8').includes(`'${site}'`), `${site} is not in web/src/site/paths.js`);
});

test('invite link: round trip, relays, hostile texts, missing game, command line', { skip, timeout: 120000 }, () => {
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_invite_link.gd'], { encoding: 'utf8', timeout: 100000, windowsHide: true, env: scratch.env });
  const text = `${r.stdout}\n${r.stderr}`;
  const lines = text.split('\n').filter((l) => l.startsWith('INV '));
  assert.ok(!/SCRIPT ERROR/.test(text), text.slice(-2000));
  assert.ok(lines.length > 20, `too few checks ran (${lines.length}):\n${text.slice(-1500)}`);
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-1500));
  assert.equal(r.status, 0, text.slice(-1500));
  assert.ok(lines.some((l) => l.startsWith('INV done (0 failed)')), lines.slice(-3).join('\n'));
});
