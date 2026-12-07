// SPDX-License-Identifier: GPL-3.0-or-later

// Runs the microphone permission's Godot check (portal/project/tests/check_voice_perm.gd) headless: the real request path of voice_perm.gd on a fake
// Android (the engine's full permission name, the signal handler, the already-granted path) and the lobby's Settings > Network > Voice flow.
// Regression for "accepting the microphone permission never turned voice chat on". The gate fails if that bug returns.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { findGodot, ownPorts, scratchEnv } from '../harness/lib/platform.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const godot = findGodot();

test('microphone permission: the real request path and the lobby flow pass headless', { skip: !godot && 'no Godot on this machine', timeout: 180_000 }, () => {
  const scratch = scratchEnv('voice-perm-test');
  try {
    const r = spawnSync(godot, ['--headless', '--path', join(here, 'project'), '--script', 'res://tests/check_voice_perm.gd'],
      { encoding: 'utf8', windowsHide: true, timeout: 150_000, env: { ...scratch.env, ...ownPorts(), COOP_PORTAL_LANG: 'en' } });
    const out = (r.stdout ?? '') + '\n' + (r.stderr ?? '');
    const lines = out.split('\n').filter((l) => l.startsWith('VPERM '));
    assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), []);
    assert.ok(lines.length >= 16, 'fewer than 16 VPERM lines: ' + lines.length);
    assert.ok(lines.some((l) => l === 'VPERM done failed=0'), 'VPERM done failed=0 missing');
    assert.ok(!/SCRIPT ERROR/.test(out), 'SCRIPT ERROR in the output:\n' + out.split('\n').filter((l) => /SCRIPT ERROR/.test(l)).join('\n'));
  } finally { scratch.cleanup(); }
});
