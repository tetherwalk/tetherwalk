// SPDX-License-Identifier: GPL-3.0-or-later

// Updating from 0.1.0-alpha.1 or alpha.2 loses nothing: portal/fixtures/<version> holds the data that version wrote (made-up names and
// addresses, written by its own classes: check_update_from_alpha1.gd --write in a copy of its code), and this project opens it headless.
// The saves and the game are made-up bytes built at run time. The second run drops one old key and must fail. Skips without Godot.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv } from '../harness/lib/platform.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const fixtureOf = (version) => join(ROOT, 'portal', 'fixtures', version);
const GODOT = findGodot();
const skip = existsSync(GODOT) ? false : 'no Godot';

function run(version, edit = (text) => text) {
  const FIXTURE = fixtureOf(version);
  const scratch = scratchEnv(version);
  try {
    const cfg = scratch.env.COOP_PORTAL_CFG;
    mkdirSync(dirname(cfg), { recursive: true });
    writeFileSync(cfg, edit(readFileSync(join(FIXTURE, 'portal.cfg'), 'utf8')));
    const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_update_from_alpha1.gd', '--', `--fixture=${FIXTURE}`], { encoding: 'utf8', timeout: 200000, windowsHide: true, env: scratch.env });
    const text = `${r.stdout}\n${r.stderr}`;
    return { status: r.status, text, lines: text.split('\n').filter((l) => l.startsWith('OLD ')) };
  } finally { scratch.cleanup(); }
}

for (const [version, name] of [['alpha1', 'alpha.1'], ['alpha2', 'alpha.2']]) {
  test(`the data of 0.1.0-${name} reads the same in this version`, { skip, timeout: 240000 }, () => {
    const r = run(version);
    assert.ok(!/SCRIPT ERROR/.test(r.text), r.text.slice(-2000));
    assert.deepEqual(r.lines.filter((l) => /=FAIL/.test(l)), [], r.text.slice(-3000));
    assert.equal(r.status, 0, r.text.slice(-3000));
    assert.ok(r.lines.some((l) => l.startsWith('OLD done failed=0')), r.text.slice(-3000));
  });

  test(`dropping one old key of ${name} is seen`, { skip, timeout: 240000 }, () => {
    const r = run(version, (text) => {
      assert.ok(text.includes('last_slot=3\n'), 'the fixture has the key');
      return text.replace('last_slot=3\n', '');
    });
    assert.ok(r.lines.some((l) => l.startsWith('OLD everything_reads_the_same=FAIL') && l.includes('last_slot')), r.text.slice(-3000));
    assert.notEqual(r.status, 0);
  });
}
