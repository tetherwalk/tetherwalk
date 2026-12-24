// SPDX-License-Identifier: GPL-3.0-or-later

// The voice chat's push-to-talk button on the room page ("Talk" / "Stop talking") fits its button in every portal language (es en fr it de; German "Sprechen"
// is the longest), at 360x800, 320x568, 960x540 and 1366x768, dark and light (check_voice_talk_fit.gd: the real room page, no ROM, no screenshot).
// It fails when the label is made longer: TF_EXTRA_TEXT appends text to the drawn label, and the second test proves the check goes red on it.
// The room page is the Godot portal's (main.gd _fill_voice_room); the phone's browser page has no voice button.
import test from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findGodot, scratchEnv, ownPorts } from '../harness/lib/platform.mjs';
import { CODES } from './lang.mjs';

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const PROJECT = join(ROOT, 'portal', 'project');
const GODOT = findGodot();
const scratch = scratchEnv('tf');
test.after(() => scratch.cleanup());
const skip = !existsSync(GODOT) ? 'no Godot' : false;

function run(extra) {
  const env = { ...scratch.env, ...ownPorts() };
  env.COOP_PORTAL_ROMS = join(dirname(scratch.env.COOP_PORTAL_CFG), 'roms');
  delete env.TF_EXTRA_TEXT;
  if (extra) env.TF_EXTRA_TEXT = extra;
  if (!existsSync(join(PROJECT, '.godot', 'extension_list.cfg'))) spawnSync(GODOT, ['--headless', '--path', PROJECT, '--import'], { windowsHide: true, timeout: 180000 });
  const r = spawnSync(GODOT, ['--headless', '--path', PROJECT, '--script', 'res://tests/check_voice_talk_fit.gd'], { encoding: 'utf8', timeout: 280000, windowsHide: true, env });
  const text = `${r.stdout}\n${r.stderr}`;
  return { r, text, lines: text.split('\n').filter((l) => l.startsWith('TF ')) };
}

test('the Talk / Stop talking button fits its button in es, en, fr, it and de (check_voice_talk_fit.gd)', { skip, timeout: 300000 }, () => {
  const { r, text, lines } = run('');
  assert.ok(!/SCRIPT ERROR|Parse Error/.test(text), text.slice(-2500));
  assert.deepEqual(lines.filter((l) => /=FAIL/.test(l)), [], text.slice(-2500));
  for (const lang of ['en', ...CODES]) {
    for (const kind of ['talk', 'stop']) {
      assert.ok(lines.some((l) => l.startsWith(`TF talk_${kind}_${lang}_dark_360x800_fits=ok`)), `${lang} ${kind}: ${text.slice(-2500)}`);
      assert.ok(lines.some((l) => l.startsWith(`TF talk_${kind}_${lang}_light_1366x768_fits=ok`)), `${lang} ${kind}: ${text.slice(-2500)}`);
    }
  }
  assert.ok(lines.some((l) => l.startsWith('TF checked_every_state=ok')), text.slice(-2500));
  assert.ok(lines.some((l) => l.startsWith('TF done failed=0')), text.slice(-2500));
  assert.equal(r.status, 0, text.slice(-1500));
});

test('the check goes red when the label is made too long', { skip, timeout: 300000 }, () => {
  const { r, lines } = run('WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW') // a wrapping button fits a long phrase by wrapping; a single word wider than the button is what overflows;
  assert.ok(lines.some((l) => /talk_.*_fits=FAIL/.test(l)), 'a long label must fail');
  assert.notEqual(r.status, 0);
});
